// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas de la cuenta opcional en la app (D13): validación, cliente HTTP de las rutas de la cuenta
// (respuestas simuladas) y gestor de la sesión (tokens, refresco, borrado y preferencias).

import Foundation
import Nucleo
import Testing
@testable import Datos

/// Servidor de cuentas simulado: tokens numerados y respuestas programables.
actor CuentasSimuladas: ServicioDeCuenta {
    var contrasenas: [String: String] = [:]
    var refrescosValidos: Set<String> = []
    var accesosValidos: Set<String> = []
    var preferencias: PreferenciasDeUsuario?
    private(set) var refrescos = 0
    private(set) var subidas: [PreferenciasDeUsuario] = []
    private(set) var cuentasBorradas = 0
    private(set) var sesionesCerradas = 0
    private var contador = 0
    var errorDeRed = false

    func tokensNuevos() -> TokensDeCuenta {
        contador += 1
        let t = TokensDeCuenta(tokenAcceso: "acceso\(contador)", caducaEn: 900, tokenRefresco: "refresco\(contador)")
        accesosValidos.insert(t.tokenAcceso)
        refrescosValidos.insert(t.tokenRefresco)
        return t
    }

    func caducarAccesos() { accesosValidos.removeAll() }
    func revocarRefrescos() { refrescosValidos.removeAll() }
    func fijarPreferencias(_ p: PreferenciasDeUsuario?) { preferencias = p }

    func crearCuenta(email: String, contrasena: String) async throws -> TokensDeCuenta {
        if errorDeRed { throw ErrorDePlataforma.red }
        guard contrasenas[email] == nil else { throw ErrorDePlataforma.conflicto(codigo: "email_en_uso") }
        contrasenas[email] = contrasena
        return tokensNuevos()
    }

    func iniciarSesion(email: String, contrasena: String) async throws -> TokensDeCuenta {
        guard contrasenas[email] == contrasena else { throw ErrorDePlataforma.noAutorizado }
        return tokensNuevos()
    }

    func refrescar(_ token: String) async throws -> TokensDeCuenta {
        refrescos += 1
        guard refrescosValidos.remove(token) != nil else { throw ErrorDePlataforma.noAutorizado }
        return tokensNuevos()
    }

    private func comprobar(_ acceso: String) throws {
        guard accesosValidos.contains(acceso) else { throw ErrorDePlataforma.noAutorizado }
    }

    func cerrarSesion(acceso: String) async throws { try comprobar(acceso); sesionesCerradas += 1 }
    func borrarCuenta(acceso: String) async throws { try comprobar(acceso); cuentasBorradas += 1 }

    func leerPreferencias(acceso: String) async throws -> PreferenciasRemotas {
        try comprobar(acceso)
        return PreferenciasRemotas(preferencias: preferencias ?? .deFabrica, guardadas: preferencias != nil)
    }

    func guardarPreferencias(_ p: PreferenciasDeUsuario, acceso: String) async throws {
        try comprobar(acceso)
        preferencias = p
        subidas.append(p)
    }

    // Vocabulario con las reglas del servidor: alias único y errores programables.
    private(set) var vocabulario: [UUID: ObjetoPersonal] = [:]
    var errorAlGuardar: ErrorDePlataforma?
    private var alGuardar: (@Sendable () async -> Void)?
    private var alLeer: (@Sendable () async -> Void)?
    private(set) var guardados = 0

    func poner(_ o: ObjetoPersonal) { vocabulario[o.id] = o }
    func quitar(_ id: UUID) { vocabulario[id] = nil }
    func fallarAlGuardar(_ e: ErrorDePlataforma?) { errorAlGuardar = e }
    func fallarRed(_ si: Bool) { errorDeRed = si }
    func enMedioDeGuardar(_ accion: (@Sendable () async -> Void)?) { alGuardar = accion }
    func enMedioDeLeer(_ accion: (@Sendable () async -> Void)?) { alLeer = accion }

    func leerVocabulario(acceso: String) async throws -> [ObjetoPersonal] {
        if errorDeRed { throw ErrorDePlataforma.red }
        try comprobar(acceso)
        let lista = Array(vocabulario.values)
        if let accion = alLeer { alLeer = nil; await accion() }
        return lista
    }

    func guardarObjeto(_ o: ObjetoPersonal, acceso: String) async throws {
        if errorDeRed { throw ErrorDePlataforma.red }
        try comprobar(acceso)
        if let e = errorAlGuardar { errorAlGuardar = nil; throw e }
        if vocabulario.values.contains(where: { $0.id != o.id && $0.alias.lowercased() == o.alias.lowercased() }) {
            throw ErrorDePlataforma.conflicto(codigo: "alias_en_uso")
        }
        vocabulario[o.id] = o
        guardados += 1
        if let accion = alGuardar { alGuardar = nil; await accion() }
    }

    func borrarObjeto(_ id: UUID, acceso: String) async throws {
        if errorDeRed { throw ErrorDePlataforma.red }
        try comprobar(acceso)
        vocabulario[id] = nil
    }
}

/// Reloj que se puede adelantar.
final class RelojManual: @unchecked Sendable {
    var ahora = Date(timeIntervalSince1970: 1_800_000_000)
}

@Suite("Cuenta en la app")
@MainActor
struct CuentaTests {
    let servidor = CuentasSimuladas()
    let secretos = SecretosEnMemoria()
    let reloj = RelojManual()

    func gestor() -> GestorDeCuenta {
        GestorDeCuenta(servicio: servidor, secretos: secretos, reloj: { [reloj] in reloj.ahora })
    }

    // MARK: Validación

    @Test func validaEmailYContrasenaAntesDeEnviar() {
        #expect(ValidacionDeCuenta.errorDeEmail("ana@ejemplo.es") == nil)
        for malo in ["", "ana", "ana@", "@ejemplo.es", "ana@ejemplo", "ana@.es", "ana @ejemplo.es", "a@b@c.es"] {
            #expect(ValidacionDeCuenta.errorDeEmail(malo) != nil, "«\(malo)»")
        }
        #expect(ValidacionDeCuenta.errorDeContrasena("1234567", email: "a@b.es") != nil)
        #expect(ValidacionDeCuenta.errorDeContrasena("12345678", email: "a@b.es") == nil)
        #expect(ValidacionDeCuenta.errorDeContrasena(String(repeating: "x", count: 129), email: "a@b.es") != nil)
        #expect(ValidacionDeCuenta.errorDeContrasena("Ana@Ejemplo.es", email: "ana@ejemplo.es") != nil)
    }

    @Test func mensajesDeErrorParaElUsuario() {
        #expect(ValidacionDeCuenta.mensaje(ErrorDePlataforma.noAutorizado, alCrear: false) == "Correo o contraseña incorrectos.")
        #expect(ValidacionDeCuenta.mensaje(ErrorDePlataforma.conflicto(codigo: "email_en_uso"), alCrear: true).contains("Ya existe"))
        #expect(ValidacionDeCuenta.mensaje(ErrorDePlataforma.limite(reintentarEn: 60), alCrear: false).contains("Demasiados intentos"))
        #expect(ValidacionDeCuenta.mensaje(ErrorDePlataforma.red, alCrear: true).contains("sin cuenta"))
    }

    // MARK: Gestor

    @Test func sinPlataformaNoHayCuenta() async {
        let g = GestorDeCuenta(servicio: nil, secretos: secretos)
        #expect(g.estado == .sinPlataforma)
        #expect(await g.iniciarSesion(email: "a@b.es", contrasena: "12345678") != nil)
    }

    @Test func altaGuardaLaSesionEnElLlaveroYSubeLasPreferencias() async {
        let g = gestor()
        g.preferenciasLocales = { PreferenciasDeUsuario(velocidadVoz: 0.8, intensidadHaptica: 0.4, guiaSonora: false) }
        #expect(await g.crearCuenta(email: " Ana@Ejemplo.es ", contrasena: "una frase larga") == nil)
        #expect(g.estado == .conectada(email: "ana@ejemplo.es"))
        #expect(secretos.leer(ClaveDeSecreto.refrescoDeCuenta) == "refresco1")
        #expect(secretos.leer(ClaveDeSecreto.emailDeCuenta) == "ana@ejemplo.es")
        // Una cuenta nueva no tiene preferencias guardadas: se suben las del teléfono.
        #expect(await servidor.subidas == [PreferenciasDeUsuario(velocidadVoz: 0.8, intensidadHaptica: 0.4, guiaSonora: false)])
        // El token de acceso nunca se guarda en el llavero.
        #expect(secretos.leer("acceso1") == nil)
    }

    @Test func alEntrarSeAplicanLasPreferenciasDeLaCuenta() async {
        _ = try? await servidor.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")
        let remotas = PreferenciasDeUsuario(velocidadVoz: 0.2, intensidadHaptica: 0.6, guiaSonora: true)
        await servidor.fijarPreferencias(remotas)
        let g = gestor()
        var recibidas: PreferenciasDeUsuario?
        g.alRecibirPreferencias = { recibidas = $0 }
        #expect(await g.iniciarSesion(email: "ana@ejemplo.es", contrasena: "12345678") == nil)
        #expect(recibidas == remotas)
        #expect(await servidor.subidas.isEmpty)
    }

    @Test func erroresDeAccesoNoAbrenSesion() async {
        _ = try? await servidor.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")
        let g = gestor()
        #expect(await g.iniciarSesion(email: "ana@ejemplo.es", contrasena: "otra cosa") == "Correo o contraseña incorrectos.")
        #expect(await g.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")?.contains("Ya existe") == true)
        #expect(await g.crearCuenta(email: "nueva@ejemplo.es", contrasena: "corta")?.contains("8 caracteres") == true)
        #expect(g.estado == .sinCuenta)
        #expect(secretos.leer(ClaveDeSecreto.refrescoDeCuenta) == nil)
    }

    @Test func laSesionSeRecuperaAlAbrirLaApp() {
        secretos.valores(["cuenta_refresco": "r", "cuenta_email": "ana@ejemplo.es"])
        #expect(gestor().estado == .conectada(email: "ana@ejemplo.es"))
    }

    @Test func refrescaCuandoElAccesoCaducaYSoloUnaVez() async throws {
        let g = gestor()
        _ = await g.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")
        let antes = await servidor.refrescos
        // Con el token aún válido no se refresca.
        _ = try await g.tokenDeAcceso()
        #expect(await servidor.refrescos == antes)
        // A menos de un minuto de caducar, sí.
        reloj.ahora += 850
        let nuevo = try await g.tokenDeAcceso()
        #expect(await servidor.refrescos == antes + 1)
        #expect(nuevo != "acceso1")
        #expect(secretos.leer(ClaveDeSecreto.refrescoDeCuenta) != "refresco1")
        // Varias peticiones a la vez comparten un único refresco (el token es de un solo uso).
        reloj.ahora += 900
        async let a = g.tokenDeAcceso()
        async let b = g.tokenDeAcceso()
        let (ta, tb) = try await (a, b)
        #expect(ta == tb)
        #expect(await servidor.refrescos == antes + 2)
    }

    @Test func un401RefrescaYRepiteLaPeticion() async throws {
        let g = gestor()
        _ = await g.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")
        await servidor.caducarAccesos()  // p. ej. el servidor reinició con otra clave
        #expect(await g.borrarCuenta() == nil)
        #expect(await servidor.cuentasBorradas == 1)
        #expect(g.estado == .sinCuenta)
        #expect(secretos.leer(ClaveDeSecreto.refrescoDeCuenta) == nil)
        #expect(secretos.leer(ClaveDeSecreto.emailDeCuenta) == nil)
    }

    @Test func refrescoRechazadoCierraLaSesionYNoDiceQueBorro() async {
        let g = gestor()
        _ = await g.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")
        await servidor.caducarAccesos()
        await servidor.revocarRefrescos()
        let fallo = await g.borrarCuenta()
        #expect(fallo?.contains("caducado") == true)
        #expect(await servidor.cuentasBorradas == 0)
        #expect(g.estado == .sinCuenta)
        #expect(g.ultimaSincronizacion?.contains("caducado") == true)
    }

    @Test func cerrarSesionLimpiaElTelefonoAunqueFalleElServidor() async {
        let g = gestor()
        _ = await g.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")
        await g.cerrarSesion()
        #expect(await servidor.sesionesCerradas == 1)
        #expect(g.estado == .sinCuenta)
        _ = await g.iniciarSesion(email: "ana@ejemplo.es", contrasena: "12345678")
        await servidor.caducarAccesos()
        await servidor.revocarRefrescos()
        await g.cerrarSesion()
        #expect(g.estado == .sinCuenta)
        #expect(secretos.leer(ClaveDeSecreto.refrescoDeCuenta) == nil)
    }

    @Test func subeLasPreferenciasTrasCambiarlas() async throws {
        let g = gestor()
        var locales = PreferenciasDeUsuario.deFabrica
        g.preferenciasLocales = { locales }
        _ = await g.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")
        locales.velocidadVoz = 0.9
        // Varios cambios seguidos (un deslizador) producen una sola subida, un segundo después.
        g.preferenciasCambiadas()
        g.preferenciasCambiadas()
        try await Task.sleep(for: .milliseconds(1500))
        let subidas = await servidor.subidas
        #expect(subidas.count == 2)  // la del alta y la del cambio
        #expect(subidas.last?.velocidadVoz == 0.9)
        #expect(g.ultimaSincronizacion == "Preferencias guardadas en la cuenta")
    }

    @Test func sinCuentaNoSeSubeNada() async throws {
        let g = gestor()
        g.preferenciasCambiadas()
        try await Task.sleep(for: .milliseconds(1200))
        #expect(await servidor.subidas.isEmpty)
    }
}

extension SecretosEnMemoria {
    func valores(_ v: [String: String]) {
        for (clave, valor) in v { try? guardar(valor, clave: clave) }
    }
}

@Suite("Cliente de la cuenta")
struct ClienteDeCuentaTests {
    @Test func altaYEntradaSinTokenYConLasCredencialesEnElCuerpo() async throws {
        let tokens = #"{"token_acceso":"a","tipo":"Bearer","caduca_en":900,"token_refresco":"r"}"#
        RedSimulada.responder("POST alta.test/v1/cuentas", .init(estado: 201, cuerpo: tokens))
        RedSimulada.responder("POST alta.test/v1/sesiones", .init(estado: 200, cuerpo: tokens))
        let cliente = try ClienteTests.cliente("alta.test")
        #expect(try await cliente.crearCuenta(email: "ana@ejemplo.es", contrasena: "12345678")
            == TokensDeCuenta(tokenAcceso: "a", caducaEn: 900, tokenRefresco: "r"))
        _ = try await cliente.iniciarSesion(email: "ana@ejemplo.es", contrasena: "12345678")
        for ruta in ["POST alta.test/v1/cuentas", "POST alta.test/v1/sesiones"] {
            #expect(RedSimulada.peticion(ruta)?.value(forHTTPHeaderField: "Authorization") == nil)
            let cuerpo = try #require(RedSimulada.cuerpo(ruta))
            #expect(try JSONSerialization.jsonObject(with: cuerpo) as? [String: String]
                == ["email": "ana@ejemplo.es", "contrasena": "12345678"])
        }
    }

    @Test func traduceLosErroresDeLaCuenta() async throws {
        RedSimulada.responder("POST errores.test/v1/cuentas", .init(estado: 409, cuerpo: #"{"codigo":"email_en_uso","mensaje":"…"}"#))
        RedSimulada.responder("POST errores.test/v1/sesiones", .init(estado: 401, cuerpo: #"{"codigo":"credenciales_invalidas","mensaje":"…"}"#))
        let cliente = try ClienteTests.cliente("errores.test")
        await #expect(throws: ErrorDePlataforma.conflicto(codigo: "email_en_uso")) {
            try await cliente.crearCuenta(email: "a@b.es", contrasena: "12345678")
        }
        await #expect(throws: ErrorDePlataforma.noAutorizado) {
            try await cliente.iniciarSesion(email: "a@b.es", contrasena: "12345678")
        }
    }

    @Test func refrescoYRutasConElTokenDeAcceso() async throws {
        RedSimulada.responder("POST rutas.test/v1/sesiones/refresco",
                              .init(estado: 200, cuerpo: #"{"token_acceso":"a2","tipo":"Bearer","caduca_en":900,"token_refresco":"r2"}"#))
        RedSimulada.responder("DELETE rutas.test/v1/sesiones/actual", .init(estado: 204, cuerpo: ""))
        RedSimulada.responder("DELETE rutas.test/v1/cuentas/yo", .init(estado: 204, cuerpo: ""))
        RedSimulada.responder("PUT rutas.test/v1/cuentas/yo/preferencias",
                              .init(estado: 200, cuerpo: #"{"velocidad_voz":0.7,"intensidad_haptica":0.5,"guia_sonora":false,"actualizada":"2026-11-19T10:00:00Z"}"#))
        let cliente = try ClienteTests.cliente("rutas.test")
        #expect(try await cliente.refrescar("r1").tokenRefresco == "r2")
        let cuerpo = try #require(RedSimulada.cuerpo("POST rutas.test/v1/sesiones/refresco"))
        #expect(try JSONSerialization.jsonObject(with: cuerpo) as? [String: String] == ["token_refresco": "r1"])
        try await cliente.cerrarSesion(acceso: "a2")
        try await cliente.borrarCuenta(acceso: "a2")
        try await cliente.guardarPreferencias(PreferenciasDeUsuario(velocidadVoz: 0.7, intensidadHaptica: 0.5, guiaSonora: false), acceso: "a2")
        for ruta in ["DELETE rutas.test/v1/sesiones/actual", "DELETE rutas.test/v1/cuentas/yo", "PUT rutas.test/v1/cuentas/yo/preferencias"] {
            #expect(RedSimulada.peticion(ruta)?.value(forHTTPHeaderField: "Authorization") == "Bearer a2")
        }
        let preferencias = try #require(RedSimulada.cuerpo("PUT rutas.test/v1/cuentas/yo/preferencias"))
        let json = try #require(try JSONSerialization.jsonObject(with: preferencias) as? [String: Any])
        #expect(Set(json.keys) == ["velocidad_voz", "intensidad_haptica", "guia_sonora"])
    }

    @Test func leeLasPreferenciasYSabeSiEstabanGuardadas() async throws {
        RedSimulada.responder("GET pref1.test/v1/cuentas/yo/preferencias",
                              .init(estado: 200, cuerpo: #"{"velocidad_voz":0.5,"intensidad_haptica":1.0,"guia_sonora":true,"actualizada":null}"#))
        RedSimulada.responder("GET pref2.test/v1/cuentas/yo/preferencias",
                              .init(estado: 200, cuerpo: #"{"velocidad_voz":0.2,"intensidad_haptica":0.3,"guia_sonora":false,"actualizada":"2026-11-19T10:00:00Z"}"#))
        let fabrica = try await ClienteTests.cliente("pref1.test").leerPreferencias(acceso: "a")
        #expect(fabrica == PreferenciasRemotas(preferencias: .deFabrica, guardadas: false))
        let guardadas = try await ClienteTests.cliente("pref2.test").leerPreferencias(acceso: "a")
        #expect(guardadas.guardadas)
        #expect(guardadas.preferencias == PreferenciasDeUsuario(velocidadVoz: 0.2, intensidadHaptica: 0.3, guiaSonora: false))
    }
}

@Suite("Cuenta de extremo a extremo contra la API real", .enabled(if: ProcessInfo.processInfo.environment["PLATAFORMA_URL"] != nil))
@MainActor
struct CuentaExtremoAExtremoTests {
    /// Alta → preferencias subidas → refresco → cierre → entrada con otra instalación (recibe las
    /// preferencias) → borrado → la contraseña ya no vale.
    @Test func altaPreferenciasRefrescoYBorrado() async throws {
        let url = try #require(URL(string: ProcessInfo.processInfo.environment["PLATAFORMA_URL"] ?? ""))
        let cliente = try #require(ClientePlataforma(base: url))
        let email = "pruebas-\(UUID().uuidString.prefix(8).lowercased())@ejemplo.es"
        let contrasena = "una frase de pruebas"
        let reloj = RelojManual()
        let telefono1 = GestorDeCuenta(servicio: cliente, secretos: SecretosEnMemoria(), reloj: { reloj.ahora })
        let mias = PreferenciasDeUsuario(velocidadVoz: 0.8, intensidadHaptica: 0.4, guiaSonora: false)
        telefono1.preferenciasLocales = { mias }
        #expect(await telefono1.crearCuenta(email: email, contrasena: contrasena) == nil)
        // Fuerza el refresco con el reloj adelantado: el servidor rota el token.
        reloj.ahora = Date().addingTimeInterval(890)
        _ = try await telefono1.tokenDeAcceso()
        reloj.ahora = Date()
        await telefono1.cerrarSesion()
        #expect(telefono1.estado == .sinCuenta)

        let telefono2 = GestorDeCuenta(servicio: cliente, secretos: SecretosEnMemoria())
        var recibidas: PreferenciasDeUsuario?
        telefono2.alRecibirPreferencias = { recibidas = $0 }
        #expect(await telefono2.iniciarSesion(email: email, contrasena: "otra contraseña") == "Correo o contraseña incorrectos.")
        #expect(await telefono2.iniciarSesion(email: email, contrasena: contrasena) == nil)
        #expect(recibidas == mias)
        #expect(await telefono2.borrarCuenta() == nil)
        #expect(await GestorDeCuenta(servicio: cliente, secretos: SecretosEnMemoria())
            .iniciarSesion(email: email, contrasena: contrasena) == "Correo o contraseña incorrectos.")
    }
}
