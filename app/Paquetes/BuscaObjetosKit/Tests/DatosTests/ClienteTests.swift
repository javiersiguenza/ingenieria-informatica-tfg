// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas del cliente HTTP de la plataforma (D12) con las respuestas del servidor simuladas en
// URLSession, y una prueba de extremo a extremo contra la API real que solo se ejecuta si se indica
// su dirección: TEST_RUNNER_PLATAFORMA_URL=http://127.0.0.1:8000 xcodebuild test …

import Foundation
import Testing
@testable import Datos

/// Intercepta las peticiones de una URLSession y responde lo programado para cada ruta.
final class RedSimulada: URLProtocol, @unchecked Sendable {
    struct Respuesta { var estado: Int; var cuerpo: String; var cabeceras: [String: String] = [:] }
    private static let cerrojo = NSLock()
    nonisolated(unsafe) private static var respuestas: [String: Respuesta] = [:]
    nonisolated(unsafe) private static var recibidas: [String: URLRequest] = [:]
    nonisolated(unsafe) private static var cuerpos: [String: Data] = [:]

    /// Cada prueba usa un servidor (host) distinto para no pisarse al ejecutarse en paralelo.
    static func sesion() -> URLSession {
        let configuracion = URLSessionConfiguration.ephemeral
        configuracion.protocolClasses = [RedSimulada.self]
        return URLSession(configuration: configuracion)
    }

    static func responder(_ clave: String, _ respuesta: Respuesta) { cerrojo.withLock { respuestas[clave] = respuesta } }
    static func peticion(_ clave: String) -> URLRequest? { cerrojo.withLock { recibidas[clave] } }
    static func cuerpo(_ clave: String) -> Data? { cerrojo.withLock { cuerpos[clave] } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let clave = "\(request.httpMethod ?? "") \(url.host ?? "")\(url.path)"
        var cuerpo = request.httpBody
        if cuerpo == nil, let flujo = request.httpBodyStream {  // URLSession entrega el cuerpo como flujo
            flujo.open()
            var datos = Data(), bufer = [UInt8](repeating: 0, count: 4096)
            while flujo.hasBytesAvailable {
                let n = flujo.read(&bufer, maxLength: bufer.count)
                if n <= 0 { break }
                datos.append(bufer, count: n)
            }
            cuerpo = datos
        }
        let respuesta: Respuesta? = Self.cerrojo.withLock {
            Self.recibidas[clave] = request
            Self.cuerpos[clave] = cuerpo
            return Self.respuestas[clave]
        }
        guard let respuesta else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let http = HTTPURLResponse(url: url, statusCode: respuesta.estado, httpVersion: "HTTP/1.1", headerFields: respuesta.cabeceras)!
        client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(respuesta.cuerpo.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Cliente de la plataforma")
struct ClienteTests {
    static func cliente(_ host: String) throws -> ClientePlataforma {
        try #require(ClientePlataforma(base: URL(string: "https://\(host)")!, sesion: RedSimulada.sesion()))
    }

    @Test func soloAdmiteHTTPSSalvoHaciaElPropioEquipo() {
        #expect(ClientePlataforma(base: URL(string: "https://tfg.example.org")!) != nil)
        #expect(ClientePlataforma(base: URL(string: "http://tfg.example.org")!) == nil)
        #expect(ClientePlataforma(base: URL(string: "http://192.168.1.20:8000")!) == nil)
        #expect(ClientePlataforma(base: URL(string: "http://127.0.0.1:8000")!) != nil)
        #expect(ClientePlataforma(base: URL(string: "http://localhost:8000")!) != nil)
        #expect(ClientePlataforma(base: URL(string: "ftp://tfg.example.org")!) == nil)
    }

    @Test func registraLaInstalacionSinEnviarNingunaCredencial() async throws {
        RedSimulada.responder("POST registro.test/v1/dispositivos",
                              .init(estado: 201, cuerpo: #"{"dispositivo_id":"6f0c","token_dispositivo":"abc123"}"#))
        let token = try await Self.cliente("registro.test").registrarDispositivo(modelo: "iPhone15,3", versionApp: "1.0 (1)")
        #expect(token == "abc123")
        let peticion = try #require(RedSimulada.peticion("POST registro.test/v1/dispositivos"))
        #expect(peticion.value(forHTTPHeaderField: "Authorization") == nil)
        #expect(peticion.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let cuerpo = try #require(RedSimulada.cuerpo("POST registro.test/v1/dispositivos"))
        #expect(try JSONSerialization.jsonObject(with: cuerpo) as? [String: String] == ["modelo": "iPhone15,3", "version_app": "1.0 (1)"])
    }

    @Test func enviaElLoteConElTokenDeDispositivo() async throws {
        RedSimulada.responder("POST lote.test/v1/metricas/lotes", .init(estado: 200, cuerpo: #"{"aceptadas":1,"repetidas":0}"#))
        let lote = try ContratoTests.lote()
        let respuesta = try await Self.cliente("lote.test").enviarLote(lote, token: "abc123")
        #expect(respuesta == RespuestaDeLote(aceptadas: 1, repetidas: 0))
        #expect(RedSimulada.peticion("POST lote.test/v1/metricas/lotes")?.value(forHTTPHeaderField: "Authorization") == "Bearer abc123")
        #expect(RedSimulada.cuerpo("POST lote.test/v1/metricas/lotes") == lote)
    }

    @Test func suprimeLaInstalacion() async throws {
        RedSimulada.responder("DELETE borrar.test/v1/dispositivos/yo", .init(estado: 204, cuerpo: ""))
        try await Self.cliente("borrar.test").suprimirDispositivo(token: "abc123")
        #expect(RedSimulada.peticion("DELETE borrar.test/v1/dispositivos/yo")?.value(forHTTPHeaderField: "Authorization") == "Bearer abc123")
    }

    @Test(arguments: [
        (401, #"{"codigo":"no_autenticado","mensaje":"…"}"#, ErrorDePlataforma.noAutorizado),
        (413, #"{"codigo":"cuerpo_demasiado_grande","mensaje":"…"}"#, .demasiadoGrande),
        (422, #"{"codigo":"escenario_desconocido","mensaje":"…"}"#, .rechazado(codigo: "escenario_desconocido")),
        (422, "<html>", .rechazado(codigo: "datos_invalidos")),
        (500, "", .servidor(estado: 500)),
        (404, #"{"codigo":"http_404","mensaje":"Not Found"}"#, .servidor(estado: 404)),
    ])
    func traduceLosErroresDelServidor(estado: Int, cuerpo: String, esperado: ErrorDePlataforma) async throws {
        let host = "error\(estado)-\(abs(cuerpo.hashValue)).test"
        RedSimulada.responder("POST \(host)/v1/metricas/lotes", .init(estado: estado, cuerpo: cuerpo))
        await #expect(throws: esperado) { try await Self.cliente(host).enviarLote(Data("{}".utf8), token: "t") }
    }

    @Test func elLimiteDePeticionesTraeLaEsperaDelServidor() async throws {
        RedSimulada.responder("POST limite.test/v1/metricas/lotes",
                              .init(estado: 429, cuerpo: #"{"codigo":"demasiadas_peticiones"}"#, cabeceras: ["Retry-After": "42"]))
        await #expect(throws: ErrorDePlataforma.limite(reintentarEn: 42)) {
            try await Self.cliente("limite.test").enviarLote(Data("{}".utf8), token: "t")
        }
    }

    @Test func sinConexionEsUnErrorDeRed() async throws {
        await #expect(throws: ErrorDePlataforma.red) {
            try await Self.cliente("sinred.test").enviarLote(Data("{}".utf8), token: "t")
        }
    }

    @Test func unaRespuestaIlegibleNoSeDaPorBuena() async throws {
        RedSimulada.responder("POST raro.test/v1/metricas/lotes", .init(estado: 200, cuerpo: "<html>proxy</html>"))
        await #expect(throws: ErrorDePlataforma.red) {
            try await Self.cliente("raro.test").enviarLote(Data("{}".utf8), token: "t")
        }
    }
}

@Suite("Extremo a extremo contra la API real", .enabled(if: ProcessInfo.processInfo.environment["PLATAFORMA_URL"] != nil))
struct ExtremoAExtremoTests {
    /// Registro → envío → reenvío sin duplicados → rechazo de texto libre → supresión → 401.
    @Test func registroEnvioReenvioYSupresion() async throws {
        let url = try #require(URL(string: ProcessInfo.processInfo.environment["PLATAFORMA_URL"] ?? ""))
        let cliente = try #require(ClientePlataforma(base: url))
        let almacen = try AlmacenSwiftData.enMemoria()
        let secretos = SecretosEnMemoria()
        let cola = ColaDeEnvio(almacen: almacen, servicio: cliente, secretos: secretos,
                               dispositivo: DatosDeDispositivo(modelo: "pruebas-app", versionApp: "1.0 (1)"), activo: { true })

        // Búsquedas recientes y con identificador nuevo en cada ejecución.
        var grabadores = [Ejemplos.gafas, Ejemplos.libre].map { GrabadorDeSesion(inicio: Date().addingTimeInterval(-60), consulta: $0) }
        var sesiones: [SesionDeMetricas] = []
        for i in grabadores.indices {
            grabadores[i].aviso(nivel: .peligro, clase: "pared", distancia: 0.3, t: 0.5)
            for f in 0..<30 { grabadores[i].fotograma(Ejemplos.visto(hito: f == 0 ? .localizado : nil), t: 1 + Double(f) / 30) }
            sesiones.append(grabadores[i].cerrar(resultado: .cancelado, t: 3))
        }
        for s in sesiones { try await almacen.guardar(s) }

        #expect(await cola.enviarPendientes() == .hecho(enviadas: 2, rechazadas: 0))
        let token = try #require(secretos.leer(ClaveDeSecreto.tokenDeDispositivo))

        // Reenviar lo mismo no duplica: el servidor las cuenta como repetidas.
        let lote = CodificacionDeMetricas.lote(try sesiones.map(CodificacionDeMetricas.codificar))
        #expect(try await cliente.enviarLote(lote, token: token) == RespuestaDeLote(aceptadas: 0, repetidas: 2))

        // El servidor rechaza un objeto descrito libremente aunque la app (modificada) lo enviara.
        var trampa = sesiones[1]
        trampa.id = UUID()
        trampa.objetoEn = "my insulin pen"
        await #expect(throws: ErrorDePlataforma.rechazado(codigo: "datos_invalidos")) {
            try await cliente.enviarLote(CodificacionDeMetricas.lote([try CodificacionDeMetricas.codificar(trampa)]), token: token)
        }

        // Escenarios (D17): la lista se lee con el token de dispositivo; una búsqueda etiquetada con
        // uno que existe se admite y con uno que no existe se rechaza el lote.
        let escenarios = try await cliente.escenarios(token: token)
        if let escenario = escenarios.first {
            var etiquetada = sesiones[0]
            etiquetada.id = UUID()
            etiquetada.escenarioID = escenario.id
            #expect(try await cliente.enviarLote(CodificacionDeMetricas.lote([try CodificacionDeMetricas.codificar(etiquetada)]),
                                                 token: token) == RespuestaDeLote(aceptadas: 1, repetidas: 0))
        }
        var inexistente = sesiones[0]
        inexistente.id = UUID()
        inexistente.escenarioID = (escenarios.map(\.id).max() ?? 0) + 1_000_000
        await #expect(throws: ErrorDePlataforma.rechazado(codigo: "escenario_desconocido")) {
            try await cliente.enviarLote(CodificacionDeMetricas.lote([try CodificacionDeMetricas.codificar(inexistente)]), token: token)
        }

        // Supresión: el token deja de valer.
        try await cliente.suprimirDispositivo(token: token)
        await #expect(throws: ErrorDePlataforma.noAutorizado) { try await cliente.enviarLote(lote, token: token) }
    }
}
