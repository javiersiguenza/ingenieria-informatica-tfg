// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas del almacén local (SwiftData en memoria), de la cola de envío con un servidor simulado y
// del registro de métricas de la app (RF-10, D12): se guarda sin red, el envío es opcional, nada se
// pierde si el servidor falla y lo que el servidor no admite no bloquea lo demás.

import Foundation
import Nucleo
import Testing
@testable import Datos

/// Secretos en memoria: el llavero real no está disponible en las pruebas del paquete.
final class SecretosEnMemoria: AlmacenDeSecretos, @unchecked Sendable {
    private let cerrojo = NSLock()
    private var valores: [String: String] = [:]
    init(_ valores: [String: String] = [:]) { self.valores = valores }
    func leer(_ clave: String) -> String? { cerrojo.withLock { valores[clave] } }
    func guardar(_ valor: String, clave: String) throws { cerrojo.withLock { valores[clave] = valor } }
    func borrar(_ clave: String) { cerrojo.withLock { valores[clave] = nil } }
}

/// Plataforma simulada: anota lo que recibe y responde lo que se le programe.
actor ServidorSimulado: ServicioDeMetricas {
    /// Decide la respuesta a un lote a partir de los identificadores que lleva y del token.
    var alRecibir: @Sendable ([String], String) -> ErrorDePlataforma? = { _, _ in nil }
    private(set) var lotes: [[String]] = []
    private(set) var registros = 0
    private(set) var guardadas: Set<String> = []
    var errorDeRegistro: ErrorDePlataforma?

    func programar(_ respuesta: @escaping @Sendable ([String], String) -> ErrorDePlataforma?) { alRecibir = respuesta }
    func fallarRegistro(_ error: ErrorDePlataforma?) { errorDeRegistro = error }

    func registrarDispositivo(modelo: String, versionApp: String) async throws -> String {
        if let errorDeRegistro { throw errorDeRegistro }
        registros += 1
        return "token-\(registros)"
    }

    func enviarLote(_ cuerpo: Data, token: String) async throws -> RespuestaDeLote {
        struct Lote: Decodable { struct Sesion: Decodable { let id: String }; let sesiones: [Sesion] }
        let ids = try JSONDecoder().decode(Lote.self, from: cuerpo).sesiones.map(\.id)
        lotes.append(ids)
        if let error = alRecibir(ids, token) { throw error }
        let nuevas = ids.filter { guardadas.insert($0).inserted }.count
        return RespuestaDeLote(aceptadas: nuevas, repetidas: ids.count - nuevas)
    }

    private(set) var suprimidos: [String] = []
    var errorDeSupresion: ErrorDePlataforma?
    func fallarSupresion(_ error: ErrorDePlataforma?) { errorDeSupresion = error }
    func suprimirDispositivo(token: String) async throws {
        if let errorDeSupresion { throw errorDeSupresion }
        suprimidos.append(token)
        guardadas.removeAll()
    }

    var listaDeEscenarios: [EscenarioDeEvaluacion] = []
    /// Tokens con los que se han pedido los escenarios; los de `tokensCaducados` responden 401.
    private(set) var peticionesDeEscenarios: [String] = []
    var tokensCaducados: Set<String> = []
    func ponerEscenarios(_ lista: [EscenarioDeEvaluacion]) { listaDeEscenarios = lista }
    func caducar(_ token: String) { tokensCaducados.insert(token) }
    func escenarios(token: String) async throws -> [EscenarioDeEvaluacion] {
        peticionesDeEscenarios.append(token)
        if tokensCaducados.contains(token) { throw ErrorDePlataforma.noAutorizado }
        return listaDeEscenarios
    }
}

final class Reloj: @unchecked Sendable {
    private let cerrojo = NSLock()
    private var ahora = Ejemplos.inicio
    var fecha: Date { cerrojo.withLock { ahora } }
    func avanzar(_ segundos: TimeInterval) { cerrojo.withLock { ahora.addTimeInterval(segundos) } }
}

func sesion(_ n: Int, consulta: ConsultaDeObjeto = Ejemplos.gafas) -> SesionDeMetricas {
    var g = GrabadorDeSesion(inicio: Ejemplos.inicio.addingTimeInterval(Double(n) * 60), consulta: consulta)
    g.fotograma(Ejemplos.visto(), t: 1)
    return g.cerrar(resultado: .cancelado, t: 2)
}

@Suite("Almacén local de métricas (SwiftData)")
struct AlmacenTests {
    @Test func guardaSinRedYDevuelveLasPendientesPorOrdenDeInicio() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let (a, b, c) = (sesion(3), sesion(1), sesion(2))
        for s in [a, b, c] { try await almacen.guardar(s) }
        #expect(try await almacen.pendientes(limite: 10).map(\.id) == [b.id, c.id, a.id])
        #expect(try await almacen.pendientes(limite: 2).count == 2)
        #expect(try await almacen.recuento() == RecuentoDeMetricas(total: 3, pendientes: 3, rechazadas: 0))
        // Lo guardado es el mismo JSON que se enviará.
        let carga = try #require(try await almacen.pendientes(limite: 1).first).carga
        #expect(try CodificacionDeMetricas.decodificar(carga) == b)
    }

    @Test func guardarDosVecesNoDuplica() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let s = sesion(1)
        try await almacen.guardar(s)
        try await almacen.guardar(s)
        #expect(try await almacen.recuento().total == 1)
    }

    @Test func lasEnviadasYLasRechazadasDejanDeEstarPendientesPeroSeConservan() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let (a, b, c) = (sesion(1), sesion(2), sesion(3))
        for s in [a, b, c] { try await almacen.guardar(s) }
        try await almacen.marcar([a.id], como: .enviada)
        try await almacen.marcar([b.id], como: .rechazada)
        #expect(try await almacen.pendientes(limite: 10).map(\.id) == [c.id])
        #expect(try await almacen.recuento() == RecuentoDeMetricas(total: 3, pendientes: 1, rechazadas: 1))
        #expect(try await almacen.todas() == [a, b, c])
    }

    @Test func borrarTodoVaciaElTelefono() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        try await almacen.guardar(sesion(1))
        try await almacen.borrarTodo()
        #expect(try await almacen.recuento() == RecuentoDeMetricas())
    }

    @Test func sobreviveAlCierreDeLaApp() async throws {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: carpeta) }
        let s = sesion(1)
        do {
            let almacen = try AlmacenSwiftData.enDisco(carpeta: carpeta)
            try await almacen.guardar(s)
        }
        let reabierto = try AlmacenSwiftData.enDisco(carpeta: carpeta)
        #expect(try await reabierto.todas() == [s])
        #expect(try await reabierto.recuento().pendientes == 1)
    }
}

@Suite("Lotes")
struct PartidorTests {
    static func guardada(_ bytes: Int) -> SesionGuardada { SesionGuardada(id: UUID(), carga: Data(count: bytes)) }

    @Test func comoMuchoVeintePorLote() {
        let lotes = PartidorDeLotes.partir((0..<45).map { _ in Self.guardada(100) })
        #expect(lotes.map(\.count) == [20, 20, 5])
    }

    @Test func nuncaSuperaElTopeDeBytesDelServidor() {
        // Búsquedas de 400 kB: caben 3 por lote bajo 1,5 MB (el servidor corta en 2 MB).
        let sesiones = (0..<7).map { _ in Self.guardada(400_000) }
        let lotes = PartidorDeLotes.partir(sesiones)
        #expect(lotes.map(\.count) == [3, 3, 1])
        #expect(lotes.flatMap { $0 }.map(\.id) == sesiones.map(\.id))  // todas, una vez y en orden
        #expect(lotes.allSatisfy { CodificacionDeMetricas.lote($0.map(\.carga)).count < 2_000_000 })
    }

    @Test func unaBusquedaEnormeVaSola() {
        #expect(PartidorDeLotes.partir([Self.guardada(10), Self.guardada(3_000_000), Self.guardada(10)]).map(\.count) == [1, 1, 1])
        #expect(PartidorDeLotes.partir([]).isEmpty)
    }

    @Test func elCuerpoDelLoteEsElJSONQueEsperaElServidor() throws {
        let (a, b) = (sesion(1), sesion(2))
        let cuerpo = CodificacionDeMetricas.lote([try CodificacionDeMetricas.codificar(a), try CodificacionDeMetricas.codificar(b)])
        struct Lote: Decodable { let sesiones: [SesionDeMetricas] }
        let decodificador = JSONDecoder()
        decodificador.dateDecodingStrategy = .iso8601
        #expect(try decodificador.decode(Lote.self, from: cuerpo).sesiones == [a, b])
    }
}

@Suite("Cola de envío (RF-10)")
struct ColaTests {
    struct Montaje {
        let almacen: AlmacenSwiftData
        let servidor = ServidorSimulado()
        let secretos = SecretosEnMemoria()
        let reloj = Reloj()
        let activo = Interruptor(true)
        let cola: ColaDeEnvio

        init() throws {
            almacen = try AlmacenSwiftData.enMemoria()
            cola = ColaDeEnvio(almacen: almacen, servicio: servidor, secretos: secretos,
                               dispositivo: DatosDeDispositivo(modelo: "iPhone15,3", versionApp: "1.0 (1)"),
                               activo: { [activo] in activo.valor }, reloj: { [reloj] in reloj.fecha })
        }

        func guardar(_ n: Int) async throws -> [SesionDeMetricas] {
            let sesiones = (1...n).map { sesion($0) }
            for s in sesiones { try await almacen.guardar(s) }
            return sesiones
        }
    }

    final class Interruptor: @unchecked Sendable {
        private let cerrojo = NSLock()
        private var estado: Bool
        init(_ estado: Bool) { self.estado = estado }
        var valor: Bool {
            get { cerrojo.withLock { estado } }
            set { cerrojo.withLock { estado = newValue } }
        }
    }

    @Test func conElEnvioDesactivadoNoSaleNadaDelTelefono() async throws {
        let m = try Montaje()
        _ = try await m.guardar(3)
        m.activo.valor = false
        #expect(await m.cola.enviarPendientes() == .inactivo)
        #expect(await m.servidor.registros == 0)
        #expect(await m.servidor.lotes.isEmpty)
        #expect(m.secretos.leer(ClaveDeSecreto.tokenDeDispositivo) == nil)
        #expect(try await m.almacen.recuento().pendientes == 3)
    }

    @Test func registraLaInstalacionUnaVezYEnviaEnLotesDeVeinte() async throws {
        let m = try Montaje()
        let sesiones = try await m.guardar(45)
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 45, rechazadas: 0))
        #expect(await m.servidor.registros == 1)
        #expect(m.secretos.leer(ClaveDeSecreto.tokenDeDispositivo) == "token-1")
        #expect(await m.servidor.lotes.map(\.count) == [20, 20, 5])
        #expect(await m.servidor.guardadas == Set(sesiones.map { $0.id.uuidString }))
        #expect(try await m.almacen.recuento() == RecuentoDeMetricas(total: 45, pendientes: 0, rechazadas: 0))
        // Sin nada pendiente no se vuelve a hablar con el servidor.
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 0, rechazadas: 0))
        #expect(await m.servidor.lotes.count == 3)
    }

    @Test func sinRedNoSePierdeNadaYSeReintentaConMasEspera() async throws {
        let m = try Montaje()
        _ = try await m.guardar(2)
        await m.servidor.programar { _, _ in .red }
        #expect(await m.cola.enviarPendientes() == .fallido(.red))
        #expect(try await m.almacen.recuento().pendientes == 2)
        // Antes de que pase la espera no se insiste.
        m.reloj.avanzar(29)
        #expect(await m.cola.enviarPendientes() == .enEspera)
        m.reloj.avanzar(2)
        #expect(await m.cola.enviarPendientes() == .fallido(.red))
        // Segundo fallo seguido: la espera se duplica (60 s).
        m.reloj.avanzar(59)
        #expect(await m.cola.enviarPendientes() == .enEspera)
        // Vuelve la red: se envía todo y la espera se olvida.
        await m.servidor.programar { _, _ in nil }
        m.reloj.avanzar(2)
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 2, rechazadas: 0))
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 0, rechazadas: 0))
    }

    @Test func respetaLaEsperaQuePideElServidor() async throws {
        let m = try Montaje()
        _ = try await m.guardar(1)
        await m.servidor.programar { _, _ in .limite(reintentarEn: 120) }
        #expect(await m.cola.enviarPendientes() == .fallido(.limite(reintentarEn: 120)))
        m.reloj.avanzar(119)
        #expect(await m.cola.enviarPendientes() == .enEspera)
    }

    @Test func siElRegistroFallaNoSeEnviaNada() async throws {
        let m = try Montaje()
        _ = try await m.guardar(1)
        await m.servidor.fallarRegistro(.servidor(estado: 503))
        #expect(await m.cola.enviarPendientes() == .fallido(.servidor(estado: 503)))
        #expect(await m.servidor.lotes.isEmpty)
        #expect(try await m.almacen.recuento().pendientes == 1)
    }

    @Test func conUnTokenQueYaNoValeSeRegistraOtraInstalacion() async throws {
        // P. ej. tras suprimir las métricas (S08): el servidor ya no conoce el token guardado.
        let m = try Montaje()
        try m.secretos.guardar("token-viejo", clave: ClaveDeSecreto.tokenDeDispositivo)
        _ = try await m.guardar(2)
        await m.servidor.programar { _, token in token == "token-viejo" ? .noAutorizado : nil }
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 2, rechazadas: 0))
        #expect(m.secretos.leer(ClaveDeSecreto.tokenDeDispositivo) == "token-1")
        #expect(await m.servidor.registros == 1)
    }

    @Test func siElTokenNuevoTampocoValeSeDejaParaMasTarde() async throws {
        let m = try Montaje()
        _ = try await m.guardar(1)
        await m.servidor.programar { _, _ in .noAutorizado }
        #expect(await m.cola.enviarPendientes() == .fallido(.noAutorizado))
        #expect(await m.servidor.registros == 2)  // el inicial y un solo reintento
        #expect(try await m.almacen.recuento().pendientes == 1)
    }

    @Test func unaBusquedaQueElServidorNoAdmiteNoBloqueaLasDemas() async throws {
        let m = try Montaje()
        let sesiones = try await m.guardar(5)
        let mala = sesiones[2].id.uuidString
        await m.servidor.programar { ids, _ in ids.contains(mala) ? .rechazado(codigo: "datos_invalidos") : nil }
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 4, rechazadas: 1))
        #expect(try await m.almacen.recuento() == RecuentoDeMetricas(total: 5, pendientes: 0, rechazadas: 1))
        #expect(await m.servidor.guardadas.count == 4)
        // La rechazada se conserva en el teléfono y no se vuelve a enviar.
        let antes = await m.servidor.lotes.count
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 0, rechazadas: 0))
        #expect(await m.servidor.lotes.count == antes)
    }

    @Test func unLoteDemasiadoGrandeSeParteHastaQueCabe() async throws {
        let m = try Montaje()
        _ = try await m.guardar(8)
        await m.servidor.programar { ids, _ in ids.count > 2 ? .demasiadoGrande : nil }
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 8, rechazadas: 0))
        #expect(await m.servidor.lotes.map(\.count) == [8, 4, 2, 2, 4, 2, 2])
    }

    @Test func reenviarUnLoteCuyaRespuestaSePerdioNoDuplica() async throws {
        let m = try Montaje()
        let sesiones = try await m.guardar(3)
        // El servidor guarda el lote pero la respuesta no llega; en el reintento todas son «repetidas».
        await m.servidor.programar { _, _ in nil }
        _ = try await m.servidor.enviarLote(
            CodificacionDeMetricas.lote(try sesiones.map(CodificacionDeMetricas.codificar)), token: "token-0")
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 3, rechazadas: 0))
        #expect(await m.servidor.guardadas.count == 3)
        #expect(try await m.almacen.recuento().pendientes == 0)
    }
}

@Suite("Registro de métricas de la app")
@MainActor
struct RegistroLocalTests {
    final class Cronometro { var t: TimeInterval = 100 }

    nonisolated static func preferencias() -> UserDefaults {
        let nombre = "pruebas.\(UUID().uuidString)"
        let p = UserDefaults(suiteName: nombre)!
        p.removePersistentDomain(forName: nombre)
        return p
    }

    @Test func elEnvioEstaDesactivadoPorDefecto() {
        #expect(AjustesDeMetricas(preferencias: Self.preferencias()).envioActivo == false)
        let registro = RegistroDeMetricasLocal(almacen: nil, cola: nil, ajustes: AjustesDeMetricas(preferencias: Self.preferencias()))
        #expect(registro.envioActivo == false)
        #expect(registro.envioDisponible == false)
    }

    /// Registro con almacén en memoria, servidor simulado y llavero en memoria.
    @MainActor
    struct Montaje {
        let almacen: AlmacenSwiftData
        let servidor = ServidorSimulado()
        let secretos = SecretosEnMemoria()
        let preferencias: UserDefaults
        let cola: ColaDeEnvio
        let registro: RegistroDeMetricasLocal

        init(preferencias: UserDefaults = RegistroLocalTests.preferencias()) throws {
            almacen = try AlmacenSwiftData.enMemoria()
            self.preferencias = preferencias
            let ajustes = AjustesDeMetricas(preferencias: preferencias)
            cola = ColaDeEnvio(almacen: almacen, servicio: servidor, secretos: secretos,
                               dispositivo: DatosDeDispositivo(modelo: "iPhone15,3", versionApp: "1.0 (1)"),
                               activo: { ajustes.envioActivo })
            registro = RegistroDeMetricasLocal(almacen: almacen, cola: cola, ajustes: ajustes)
        }

        func buscar(_ n: Int) async {
            for _ in 0..<n {
                registro.iniciarBusqueda(Ejemplos.gafas, preparacion: [:])
                registro.finalizarBusqueda(.cancelado)
            }
            await registro.esperarGuardado()
        }
    }

    @Test func laPreferenciaDeEnvioSeRecuerdaConElConsentimiento() throws {
        let preferencias = Self.preferencias()
        let m = try Montaje(preferencias: preferencias)
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        let ajustes = AjustesDeMetricas(preferencias: preferencias)
        #expect(ajustes.envioActivo)
        #expect(ajustes.consentimiento?.version == TextoDePrivacidad.version)
        #expect(try Montaje(preferencias: preferencias).registro.envioActivo)
    }

    @Test func sinPlataformaNoSePuedeActivar() {
        let registro = RegistroDeMetricasLocal(almacen: nil, cola: nil, ajustes: AjustesDeMetricas(preferencias: Self.preferencias()))
        registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        #expect(registro.envioActivo == false)
    }

    @Test func unEnvioActivadoSinElTextoVigenteSeDesactiva() throws {
        // Como en el iPhone del autor: activado antes de D16, sin consentimiento guardado.
        let preferencias = Self.preferencias()
        let ajustes = AjustesDeMetricas(preferencias: preferencias)
        ajustes.envioActivo = true
        #expect(try Montaje(preferencias: preferencias).registro.envioActivo == false)
        ajustes.envioActivo = true
        ajustes.consentimiento = ("2026-01-01", Date())
        #expect(try Montaje(preferencias: preferencias).registro.envioActivo == false)
    }

    @Test func desactivarRetiraElConsentimiento() throws {
        let m = try Montaje()
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        m.registro.desactivarEnvio()
        let ajustes = AjustesDeMetricas(preferencias: m.preferencias)
        #expect(ajustes.envioActivo == false)
        #expect(ajustes.consentimiento == nil)
    }

    @Test func borrarMisMetricasLasSuprimeDelServidorYDelTelefono() async throws {
        let m = try Montaje()
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        await m.buscar(3)
        #expect(await m.servidor.guardadas.count == 3)

        #expect(await m.registro.borrarMisMetricas() == nil)
        #expect(await m.servidor.suprimidos == ["token-1"])
        #expect(try await m.almacen.recuento().total == 0)
        #expect(m.registro.estado == EstadoDeMetricas())
        #expect(m.secretos.leer(ClaveDeSecreto.tokenDeDispositivo) == nil)
        #expect(m.registro.envioActivo == false)
        #expect(AjustesDeMetricas(preferencias: m.preferencias).consentimiento == nil)

        // Lo que se busque después no sale del teléfono hasta volver a aceptar; entonces, como
        // instalación nueva.
        await m.buscar(1)
        #expect(await m.servidor.registros == 1)
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        #expect(await m.cola.enviarPendientes() == .hecho(enviadas: 1, rechazadas: 0))
        #expect(await m.servidor.registros == 2)
    }

    @Test func siNuncaSeEnvioNadaSoloSeBorraElTelefono() async throws {
        let m = try Montaje()
        await m.buscar(2)
        #expect(await m.registro.borrarMisMetricas() == nil)
        #expect(await m.servidor.suprimidos.isEmpty)
        #expect(try await m.almacen.recuento().total == 0)
    }

    @Test func siElServidorYaNoConoceLaInstalacionSeDaPorBorrada() async throws {
        let m = try Montaje()
        try m.secretos.guardar("token-purgado", clave: ClaveDeSecreto.tokenDeDispositivo)
        await m.buscar(1)
        await m.servidor.fallarSupresion(.noAutorizado)
        #expect(await m.registro.borrarMisMetricas() == nil)
        #expect(m.secretos.leer(ClaveDeSecreto.tokenDeDispositivo) == nil)
        #expect(try await m.almacen.recuento().total == 0)
    }

    @Test func sinRedNoSeBorraNadaYSeAvisa() async throws {
        let m = try Montaje()
        m.registro.activarEnvio(aceptando: TextoDePrivacidad.version)
        await m.buscar(2)
        _ = await m.cola.enviarPendientes()
        await m.servidor.fallarSupresion(.red)
        let error = try #require(await m.registro.borrarMisMetricas())
        #expect(error.contains("sin conexión"))
        #expect(m.secretos.leer(ClaveDeSecreto.tokenDeDispositivo) == "token-1")
        #expect(try await m.almacen.recuento().total == 2)
        #expect(m.registro.envioActivo == false)  // el consentimiento se retira igualmente

        await m.servidor.fallarSupresion(nil)
        #expect(await m.registro.borrarMisMetricas() == nil)
        #expect(await m.servidor.suprimidos == ["token-1"])
    }

    @Test func cadaBusquedaTerminadaSeGuardaEnElTelefonoSinRedNiCuenta() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let cronometro = Cronometro()
        let registro = RegistroDeMetricasLocal(almacen: almacen, cola: nil, ajustes: AjustesDeMetricas(preferencias: Self.preferencias()),
                                               reloj: { cronometro.t }, fecha: { Ejemplos.inicio })
        registro.iniciarBusqueda(Ejemplos.gafas, preparacion: [.codificador: 0.4])
        cronometro.t += 2.1
        registro.registrarLatencia(.obstaculos, milisegundos: 4)
        registro.registrarFotograma(Ejemplos.visto(0.71, a: 1.8, hito: .localizado))
        registro.registrarAviso(EstadoObstaculo(distancia: 0.4, tipo: "pared", nivel: .peligro))
        registro.registrarAviso(EstadoObstaculo(distancia: 0.1, nivel: .peligro, pegadoACamara: true))
        cronometro.t += 3
        registro.finalizarBusqueda(.cancelado)
        await registro.guardado?.value

        let guardada = try #require(try await almacen.todas().first)
        #expect(guardada.inicio == Ejemplos.inicio)
        #expect(guardada.duracionMs == 5100)
        #expect(guardada.objetoEn == "glasses")
        #expect(guardada.eventos(.deteccion).map(\.tMs) == [2100])
        #expect(guardada.eventos(.aviso).map(\.datos["clase"]) == [.codigo("pared"), .codigo("pegado")])
        #expect(guardada.latencia(.codificador)?.datos["n"] == .entero(1))
        #expect(guardada.latencia(.obstaculos) != nil)
        #expect(registro.estado.recuento == RecuentoDeMetricas(total: 1, pendientes: 1, rechazadas: 0))
        #expect(registro.estado.ultimaBusqueda == "cancelado en 5.1 s · 0.2 fot/s · señal p95 40 ms")
    }

    @Test func unaBusquedaNuevaCierraLaAnteriorComoCancelada() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let registro = RegistroDeMetricasLocal(almacen: almacen, cola: nil, ajustes: AjustesDeMetricas(preferencias: Self.preferencias()))
        registro.iniciarBusqueda(Ejemplos.gafas, preparacion: [:])
        registro.iniciarBusqueda(Ejemplos.libre, preparacion: [:])
        registro.finalizarBusqueda(.encontrado)
        registro.finalizarBusqueda(.encontrado)  // sin búsqueda abierta no hace nada
        await registro.guardado?.value
        let guardadas = try await almacen.todas()
        #expect(guardadas.map(\.resultado) == [.cancelado, .encontrado])
        #expect(guardadas.map(\.objetoEn) == ["glasses", nil])
    }

    @Test func fueraDeUnaBusquedaNoSeRegistraNada() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let registro = RegistroDeMetricasLocal(almacen: almacen, cola: nil, ajustes: AjustesDeMetricas(preferencias: Self.preferencias()))
        registro.registrarLatencia(.obstaculos, milisegundos: 4)
        registro.registrarAviso(EstadoObstaculo(distancia: 0.4, tipo: "pared", nivel: .peligro))
        registro.registrarFotograma(Ejemplos.visto())
        registro.finalizarBusqueda(.cancelado)
        await registro.guardado?.value
        #expect(try await almacen.recuento().total == 0)
    }

    @Test func elTiempoEnSegundoPlanoNoCuentaEnLasMetricas() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let cronometro = Cronometro()
        let registro = RegistroDeMetricasLocal(almacen: almacen, cola: nil, ajustes: AjustesDeMetricas(preferencias: Self.preferencias()),
                                               reloj: { cronometro.t }, fecha: { Ejemplos.inicio })
        registro.iniciarBusqueda(Ejemplos.gafas, preparacion: [:])
        cronometro.t += 2
        registro.registrarFotograma(Ejemplos.visto())
        registro.pausarBusqueda()
        await registro.esperarGuardado()
        // Guardada por si iOS cierra la app, pero ni cuenta ni se puede enviar todavía.
        #expect(try await almacen.pendientes(limite: 10).isEmpty)
        #expect(try await almacen.recuento().total == 0)
        cronometro.t += 700
        registro.reanudarBusqueda()
        cronometro.t += 2
        registro.registrarFotograma(Ejemplos.visto())
        registro.finalizarBusqueda(.encontrado)
        await registro.esperarGuardado()
        let guardadas = try await almacen.todas()
        #expect(guardadas.map(\.resultado) == [.encontrado])
        #expect(guardadas.first?.duracionMs == 4000)
        #expect(guardadas.first?.fpsMedio == 0.5)
        #expect(try await almacen.pendientes(limite: 10).count == 1)
    }

    @Test func siIOSCierraLaAppLaBusquedaSeRecuperaAlAbrirla() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let cronometro = Cronometro()
        let ajustes = AjustesDeMetricas(preferencias: Self.preferencias())
        let antes = RegistroDeMetricasLocal(almacen: almacen, cola: nil, ajustes: ajustes, reloj: { cronometro.t })
        antes.iniciarBusqueda(Ejemplos.gafas, preparacion: [:])
        cronometro.t += 26
        antes.pausarBusqueda()
        await antes.esperarGuardado()
        let despues = RegistroDeMetricasLocal(almacen: almacen, cola: nil, ajustes: ajustes)
        await despues.esperarGuardado()
        let guardadas = try await almacen.todas()
        #expect(guardadas.map(\.resultado) == [.cancelado])
        #expect(guardadas.map(\.duracionMs) == [26000])
        #expect(despues.estado.recuento.pendientes == 1)
    }

    @Test func unaBusquedaTerminadaNoVuelveAAbierta() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        var grabador = GrabadorDeSesion(inicio: Ejemplos.inicio, consulta: Ejemplos.gafas)
        let sesion = grabador.cerrar(resultado: .encontrado, t: 5)
        try await almacen.guardar(sesion)
        try await almacen.guardarAbierta(sesion)
        #expect(try await almacen.pendientes(limite: 10).count == 1)
    }

    @Test func soloSeEnviaSiElUsuarioLoActiva() async throws {
        let almacen = try AlmacenSwiftData.enMemoria()
        let servidor = ServidorSimulado()
        let ajustes = AjustesDeMetricas(preferencias: Self.preferencias())
        let cola = ColaDeEnvio(almacen: almacen, servicio: servidor, secretos: SecretosEnMemoria(),
                               dispositivo: DatosDeDispositivo(modelo: "iPhone15,3", versionApp: "1.0 (1)"),
                               activo: { ajustes.envioActivo })
        let registro = RegistroDeMetricasLocal(almacen: almacen, cola: cola, ajustes: ajustes)
        #expect(registro.envioDisponible)

        registro.iniciarBusqueda(Ejemplos.gafas, preparacion: [:])
        registro.finalizarBusqueda(.cancelado)
        await registro.guardado?.value
        #expect(await servidor.registros == 0)
        #expect(registro.estado.recuento.pendientes == 1)

        // Al activarlo se envía lo pendiente y, desde entonces, cada búsqueda al terminar.
        ajustes.envioActivo = true
        ajustes.consentimiento = (TextoDePrivacidad.version, Date())
        let activado = RegistroDeMetricasLocal(almacen: almacen, cola: cola, ajustes: ajustes)
        activado.iniciarBusqueda(Ejemplos.libre, preparacion: [:])
        activado.finalizarBusqueda(.cancelado)
        await activado.guardado?.value
        #expect(await servidor.guardadas.count == 2)
        #expect(activado.estado.recuento == RecuentoDeMetricas(total: 2, pendientes: 0, rechazadas: 0))
        #expect(activado.estado.ultimoEnvio == "enviadas 2")
    }
}

@Suite("Datos del dispositivo")
struct DispositivoTests {
    @Test func modeloYVersionCumplenElFormatoDelServidor() {
        let d = DatosDeDispositivo.actual()
        #expect(d.modelo.wholeMatch(of: #/[A-Za-z0-9,._ -]{1,32}/#) != nil)
        #expect(d.versionApp.wholeMatch(of: #/[A-Za-z0-9.()+ -]{1,24}/#) != nil)
    }
}
