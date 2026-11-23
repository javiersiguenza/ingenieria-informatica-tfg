// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas del vocabulario personal (D13): almacén, cambios sin red y sincronización con la cuenta.

import Foundation
import Nucleo
import Testing
@testable import Datos

@MainActor
final class VocabularioEnMemoria: AlmacenDeVocabulario {
    var estado = EstadoDeVocabulario()
    var falla = false
    func leer() throws -> EstadoDeVocabulario { estado }
    func guardar(_ e: EstadoDeVocabulario) throws {
        if falla { throw CocoaError(.fileWriteOutOfSpace) }
        estado = e
    }
}

@Suite("Vocabulario personal")
@MainActor
struct VocabularioTests {
    let servidor = CuentasSimuladas()
    let gafas = ObjetoPersonal(alias: "mis gafas de leer", descripcionEn: "black glasses")

    /// Un teléfono con la sesión iniciada.
    func telefono(_ email: String = "ana@ejemplo.es") async
        -> (GestorDeCuenta, GestorDeVocabulario, VocabularioEnMemoria) {
        let almacen = VocabularioEnMemoria()
        let cuenta = GestorDeCuenta(servicio: servidor, secretos: SecretosEnMemoria())
        let vocabulario = GestorDeVocabulario(almacen: almacen, cuenta: cuenta)
        if await cuenta.crearCuenta(email: email, contrasena: "12345678") != nil {
            _ = await cuenta.iniciarSesion(email: email, contrasena: "12345678")
        }
        return (cuenta, vocabulario, almacen)
    }

    @Test func unObjetoDescritoEnUnTelefonoApareceEnOtro() async {
        let (_, v1, _) = await telefono()
        #expect(v1.guardar(gafas) == nil)
        await v1.sincronizar()
        #expect(!v1.pendienteDeSubir)
        let (_, v2, _) = await telefono()
        #expect(v2.objetos == [gafas])
        // Y el borrado en el segundo llega al primero.
        v2.borrar(gafas.id)
        await v2.sincronizar()
        await v1.sincronizar()
        #expect(v1.objetos.isEmpty)
    }

    @Test func sinRedSeGuardaEnElTelefonoYSeSubeDespues() async {
        let (cuenta, v, almacen) = await telefono()
        await servidor.fallarRed(true)
        v.guardar(gafas)
        await v.sincronizar()
        #expect(v.objetos == [gafas])
        #expect(v.pendienteDeSubir)
        // Sobrevive a cerrar la app.
        let otro = GestorDeVocabulario(almacen: almacen, cuenta: cuenta)
        #expect(otro.objetos == [gafas])
        #expect(otro.pendienteDeSubir)
        await servidor.fallarRed(false)
        await otro.sincronizar()
        #expect(!otro.pendienteDeSubir)
        #expect(await servidor.vocabulario[gafas.id] == gafas)
    }

    @Test func borradoSinRedNoVuelveAAparecer() async {
        let (_, v, _) = await telefono()
        v.guardar(gafas)
        await v.sincronizar()
        await servidor.fallarRed(true)
        v.borrar(gafas.id)
        await v.sincronizar()
        #expect(v.objetos.isEmpty)
        await servidor.fallarRed(false)
        await v.sincronizar()
        #expect(v.objetos.isEmpty)
        #expect(await servidor.vocabulario.isEmpty)
    }

    @Test func noSePierdeElCambioHechoMientrasSeSube() async {
        let (_, v, _) = await telefono()
        let cambiado = ObjetoPersonal(id: gafas.id, alias: gafas.alias, descripcionEn: "red glasses")
        await servidor.enMedioDeGuardar { @MainActor in v.guardar(cambiado) }
        v.guardar(gafas)
        await v.sincronizar()
        #expect(v.objetos == [cambiado])
        await v.sincronizar()
        #expect(await servidor.vocabulario[gafas.id] == cambiado)
        #expect(!v.pendienteDeSubir)
    }

    @Test func noReviveLoBorradoMientrasSeLeeLaLista() async {
        let (_, v, _) = await telefono()
        v.guardar(gafas)
        await servidor.enMedioDeLeer { @MainActor in v.borrar(gafas.id) }
        await v.sincronizar()
        #expect(v.objetos.isEmpty)
        await v.sincronizar()
        #expect(await servidor.vocabulario.isEmpty)
    }

    @Test func mismoNombreEnDosTelefonosNoPierdeNinguno() async {
        let (_, v, _) = await telefono()
        let otro = ObjetoPersonal(alias: "Mis gafas de leer", descripcionEn: "red glasses")
        await servidor.poner(otro)
        v.guardar(gafas)
        await v.sincronizar()
        #expect(v.objetos.map(\.alias) == ["Mis gafas de leer", "mis gafas de leer 2"])
        #expect(await servidor.vocabulario.count == 2)
    }

    @Test func identificadorOcupadoSeCambia() async {
        let (_, v, _) = await telefono()
        await servidor.fallarAlGuardar(.conflicto(codigo: "identificador_en_uso"))
        v.guardar(gafas)
        await v.sincronizar()
        #expect(v.objetos.count == 1)
        #expect(v.objetos.first?.id != gafas.id)
        #expect(!v.pendienteDeSubir)
    }

    @Test(arguments: [ErrorDePlataforma.conflicto(codigo: "vocabulario_lleno"), .rechazado(codigo: "datos_invalidos")])
    func loQueLaCuentaNoAdmiteQuedaEnElTelefono(_ error: ErrorDePlataforma) async {
        let (_, v, _) = await telefono()
        await servidor.fallarAlGuardar(error)
        v.guardar(gafas)
        await v.sincronizar()
        #expect(v.objetos == [gafas])
        #expect(v.aviso?.contains("mis gafas de leer") == true)
    }

    @Test func alCerrarLaSesionSeBorraDelTelefonoSoloSiEstaSubido() async {
        let (cuenta, v, almacen) = await telefono()
        v.guardar(gafas)
        await cuenta.cerrarSesion()
        #expect(v.objetos.isEmpty)
        #expect(almacen.estado.objetos.isEmpty)
        #expect(await servidor.vocabulario[gafas.id] == gafas)
        // Sin conexión no se pierde: espera a que vuelva la misma cuenta.
        _ = await cuenta.iniciarSesion(email: "ana@ejemplo.es", contrasena: "12345678")
        let llaves = ObjetoPersonal(alias: "llaves del coche", descripcionEn: "keys")
        await servidor.fallarRed(true)
        v.guardar(llaves)
        await cuenta.cerrarSesion()
        #expect(almacen.estado.hayCambiosSinSubir)
        await servidor.fallarRed(false)
        _ = await cuenta.iniciarSesion(email: "ana@ejemplo.es", contrasena: "12345678")
        #expect(v.objetos.count == 2)
        #expect(await servidor.vocabulario[llaves.id] == llaves)
    }

    @Test func otraCuentaNoVeNiSubeLoDeLaAnterior() async {
        let (cuenta, v, _) = await telefono()
        await servidor.fallarRed(true)
        v.guardar(gafas)
        await cuenta.cerrarSesion()
        await servidor.fallarRed(false)
        _ = await cuenta.crearCuenta(email: "luis@ejemplo.es", contrasena: "12345678")
        #expect(v.objetos.isEmpty)
        #expect(await servidor.vocabulario.isEmpty)
    }

    @Test func alBorrarLaCuentaSeBorraDelTelefono() async {
        let (cuenta, v, almacen) = await telefono()
        v.guardar(gafas)
        await v.sincronizar()
        #expect(await cuenta.borrarCuenta() == nil)
        #expect(v.objetos.isEmpty)
        #expect(almacen.estado == EstadoDeVocabulario())
    }

    @Test func compruebaLoQueSeGuarda() async {
        let (_, v, almacen) = await telefono()
        #expect(v.guardar(ObjetoPersonal(alias: " \u{200B} ", descripcionEn: "x")) != nil)
        #expect(v.guardar(ObjetoPersonal(alias: "a", descripcionEn: " ")) != nil)
        #expect(v.guardar(ObjetoPersonal(alias: String(repeating: "a", count: 81), descripcionEn: "x")) != nil)
        #expect(v.guardar(gafas) == nil)
        // El mismo alias dicho de otra forma.
        #expect(v.guardar(ObjetoPersonal(alias: "Las GAFAS de léer", descripcionEn: "x")) != nil)
        almacen.falla = true
        #expect(v.guardar(ObjetoPersonal(alias: "taza", descripcionEn: "mug")) != nil)
        #expect(v.objetos == [gafas])
    }

    @Test func elAlmacenRecuperaTodo() throws {
        let carpeta = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: carpeta) }
        var e = EstadoDeVocabulario()
        e.propietario = "ana@ejemplo.es"
        e.objetos = [gafas]
        e.pendientes = [gafas.id]
        e.borrados = [UUID()]
        try AlmacenDeVocabularioSwiftData(carpeta: carpeta).guardar(e)
        let almacen = try AlmacenDeVocabularioSwiftData(carpeta: carpeta)
        #expect(try almacen.leer() == e)
        e.objetos = []
        e.pendientes = []
        e.borrados = [gafas.id]
        try almacen.guardar(e)
        #expect(try almacen.leer() == e)
        try almacen.guardar(EstadoDeVocabulario())
        #expect(try almacen.leer() == EstadoDeVocabulario())
    }
}

@Suite("Cliente del vocabulario")
struct ClienteDeVocabularioTests {
    @Test func rutasYCuerpo() async throws {
        let id = UUID(uuidString: "0B0E7C1A-1111-4222-8333-444455556666")!
        let ruta = "voc.test/v1/cuentas/yo/vocabulario"
        RedSimulada.responder("GET \(ruta)", .init(estado: 200, cuerpo:
            #"[{"id":"0b0e7c1a-1111-4222-8333-444455556666","alias":"mis gafas","descripcion_en":"black glasses","actualizado":"2026-11-23T10:00:00Z"}]"#))
        RedSimulada.responder("PUT \(ruta)/0b0e7c1a-1111-4222-8333-444455556666", .init(estado: 201, cuerpo: "{}"))
        RedSimulada.responder("DELETE \(ruta)/0b0e7c1a-1111-4222-8333-444455556666", .init(estado: 204, cuerpo: ""))
        let cliente = try ClienteTests.cliente("voc.test")
        let objeto = ObjetoPersonal(id: id, alias: "mis gafas", descripcionEn: "black glasses")
        #expect(try await cliente.leerVocabulario(acceso: "a") == [objeto])
        try await cliente.guardarObjeto(objeto, acceso: "a")
        try await cliente.borrarObjeto(id, acceso: "a")
        let put = "PUT \(ruta)/0b0e7c1a-1111-4222-8333-444455556666"
        #expect(RedSimulada.peticion(put)?.value(forHTTPHeaderField: "Authorization") == "Bearer a")
        let cuerpo = try #require(RedSimulada.cuerpo(put))
        #expect(try JSONSerialization.jsonObject(with: cuerpo) as? [String: String]
            == ["alias": "mis gafas", "descripcion_en": "black glasses"])
    }

    @Test func respuestaIlegibleNoEsUnVocabularioVacio() async throws {
        RedSimulada.responder("GET voc2.test/v1/cuentas/yo/vocabulario", .init(estado: 200, cuerpo: "{}"))
        let cliente = try ClienteTests.cliente("voc2.test")
        await #expect(throws: ErrorDePlataforma.red) { try await cliente.leerVocabulario(acceso: "a") }
    }
}

@Suite("Vocabulario de extremo a extremo contra la API real", .enabled(if: ProcessInfo.processInfo.environment["PLATAFORMA_URL"] != nil))
@MainActor
struct VocabularioExtremoAExtremoTests {
    /// RF-19: un objeto descrito en un dispositivo aparece en otro tras iniciar sesión.
    @Test func dosTelefonos() async throws {
        let url = try #require(URL(string: ProcessInfo.processInfo.environment["PLATAFORMA_URL"] ?? ""))
        let cliente = try #require(ClientePlataforma(base: url))
        let email = "pruebas-\(UUID().uuidString.prefix(8).lowercased())@ejemplo.es"
        func telefono() -> (GestorDeCuenta, GestorDeVocabulario) {
            let c = GestorDeCuenta(servicio: cliente, secretos: SecretosEnMemoria())
            return (c, GestorDeVocabulario(almacen: VocabularioEnMemoria(), cuenta: c))
        }
        let (c1, v1) = telefono(), (c2, v2) = telefono()
        #expect(await c1.crearCuenta(email: email, contrasena: "una frase de pruebas") == nil)
        let gafas = ObjetoPersonal(alias: "mis gafas de leer", descripcionEn: "black glasses")
        v1.guardar(gafas)
        await v1.sincronizar()
        #expect(!v1.pendienteDeSubir)
        #expect(await c2.iniciarSesion(email: email, contrasena: "una frase de pruebas") == nil)
        #expect(v2.objetos == [gafas])
        // Conflicto de nombre real del servidor.
        v2.borrar(gafas.id)
        v2.guardar(ObjetoPersonal(alias: "Llaves", descripcionEn: "keys"))
        await v2.sincronizar()
        v1.guardar(ObjetoPersonal(alias: "llaves", descripcionEn: "old keys"))
        await v1.sincronizar()
        #expect(v1.objetos.map(\.alias) == ["Llaves", "llaves 2"])
        await c1.cerrarSesion()
        #expect(v1.objetos.isEmpty)
        #expect(await c2.borrarCuenta() == nil)
        #expect(v2.objetos.isEmpty)
    }
}
