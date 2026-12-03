// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Auditoría automática de accesibilidad (D11): recorre la app entera en el simulador como lo haría
// un usuario (bienvenida de 5 pasos, alta de una cuenta, pantalla de búsqueda, ajustes, mis objetos,
// privacidad, consentimiento de métricas, evaluación con el modo de pruebas, cuenta y borrado) y en cada pantalla ejecuta la auditoría
// de Xcode (`performAccessibilityAudit`, el mismo motor que el Accessibility Inspector): contraste,
// elementos sin descripción, zonas táctiles pequeñas, texto recortado, Dynamic Type, rasgos…
//
// Se ejecuta dos veces: con el tamaño de letra por defecto y con el mayor tamaño de accesibilidad
// (AX5), donde aparecen los recortes. Necesita la API local (servidor/README.md) en
// http://127.0.0.1:8000 para crear la cuenta; sin ella, la prueba se omite.
// Cada incidencia se escribe en el registro con el prefijo «AUDITORIA|». Las únicas que se aceptan
// están en `aceptadas`, cada una con su motivo (ver app/AUDITORIA_ACCESIBILIDAD.md).

import XCTest

final class AuditoriaDeAccesibilidadTests: XCTestCase {
    static let plataforma = "http://127.0.0.1:8000"

    override func setUp() {
        continueAfterFailure = true
    }

    func testRecorridoConLetraPorDefecto() throws {
        try recorrer(tamano: nil)
    }

    func testRecorridoConLetraDeAccesibilidadMaxima() throws {
        try recorrer(tamano: "UICTContentSizeCategoryAccessibilityXXXL")
    }

    // MARK: - Recorrido

    private func recorrer(tamano: String?) throws {
        try XCTSkipUnless(apiDisponible(), "API local no disponible en \(Self.plataforma)")
        let app = XCUIApplication()
        app.launchArguments = ["-PlataformaURL", Self.plataforma, "-ajustes.bienvenidaCompletada", "NO",
                               "-ajustes.modoDePruebas", "NO", "-AppleLanguages", "(es)", "-AppleLocale", "es_ES"]
        if let tamano { app.launchArguments += ["-UIPreferredContentSizeCategoryName", tamano] }
        app.launch()
        let sufijo = tamano == nil ? "" : " (AX5)"

        // Bienvenida
        esperar(app.staticTexts["Paso 1 de 5. Esto es Rastro"], "paso 1")
        auditar(app, "Bienvenida 1 · presentación" + sufijo)
        pulsar(app.buttons["Continuar"])
        auditar(app, "Bienvenida 2 · cómo se usa" + sufijo)
        pulsar(app.buttons["Continuar"])
        auditar(app, "Bienvenida 3 · permisos" + sufijo)
        pulsar(app.buttons["Dar permisos"])
        aceptarAvisosDelSistema(app)
        pulsar(app.buttons["Continuar"])

        // Cuenta: nueva en cada ejecución, creada por la API (en el simulador, «Crear cuenta» abre
        // la sugerencia de contraseña segura de iOS y la prueba no puede escribir la suya); se entra
        // con «Iniciar sesión» y se borra desde la app al final.
        let correo = app.textFields["Correo electrónico"]
        esperar(app.staticTexts["Paso 4 de 5. Tu cuenta"], "paso 4")
        // Con letra AX5 el formulario queda bajo el borde y sus filas aún no existen.
        for _ in 0..<6 where !correo.exists && !app.buttons["Continuar"].exists { app.swipeUp() }
        if correo.exists {
            pulsar(opcion(app, "Crear cuenta"))
            auditar(app, "Bienvenida 4 · cuenta, crear" + sufijo)
            pulsar(opcion(app, "Iniciar sesión"))
            // El botón del formulario, no el segmento del mismo nombre; vacío: muestra el error.
            pulsar(botonDelFormulario(app, "Iniciar sesión"))
            buscar(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Error:'")).firstMatch, "error de la cuenta")
            auditar(app, "Bienvenida 4 · cuenta, iniciar sesión con error" + sufijo)
            let email = "auditoria-\(UUID().uuidString.prefix(8).lowercased())@ejemplo.com"
            let contrasena = "clave-de-prueba-larga"
            XCTAssertTrue(crearCuentaPorLaAPI(email: email, contrasena: contrasena), "alta por la API")
            pulsar(correo)
            // Intro pasa el foco a la contraseña como haría el usuario (con AX5 y el teclado
            // abierto el campo queda fuera de la pantalla y no se puede pulsar).
            correo.typeText(email + "\n")
            let clave = app.secureTextFields["Contraseña"]
            esperar(clave, "campo de contraseña")
            clave.typeText(contrasena + "\n")
            cerrarGuardarContrasena(app)
        }
        esperar(app.buttons["Continuar"], "Continuar tras la cuenta", 20)
        // Espera a que el formulario termine de irse: si no, la auditoría mide su texto a medio retirar.
        let formulario = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Para usar Rastro'")).firstMatch
        _ = formulario.waitForNonExistence(timeout: 10)
        auditar(app, "Bienvenida 4 · sesión iniciada" + sufijo)
        pulsar(app.buttons["Continuar"])
        auditar(app, "Bienvenida 5 · todo listo" + sufijo)
        pulsar(app.buttons["Empezar"])

        // Búsqueda
        esperar(app.buttons["Zona de búsqueda"], "zona de búsqueda")
        auditar(app, "Pantalla de búsqueda" + sufijo)

        // Ajustes y sus pantallas
        pulsar(app.buttons["Ajustes"])
        esperar(app.navigationBars["Ajustes"], "ajustes")
        auditar(app, "Ajustes" + sufijo)

        pulsar(enlace(app, "Mis objetos"))
        esperar(app.navigationBars["Mis objetos"], "mis objetos")
        auditar(app, "Mis objetos" + sufijo)
        if tamano != nil {
            // Con AX5 la lista queda bajo el borde inferior: se audita también desplazada.
            app.swipeUp()
            auditar(app, "Mis objetos, desplazada" + sufijo)
            app.swipeDown()
        }
        pulsar(enlace(app, "Añadir un objeto"))
        esperar(app.navigationBars["Añadir un objeto"], "añadir objeto")
        pulsar(app.buttons["Guardar"])  // vacío: muestra el error
        esperar(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Error:'")).firstMatch, "error de mis objetos")
        auditar(app, "Añadir un objeto, con error" + sufijo)
        volver(app)
        volver(app)

        pulsar(enlace(app, "Privacidad"))
        esperar(app.navigationBars["Privacidad"], "privacidad")
        auditar(app, "Privacidad" + sufijo)
        let envio = app.switches["Enviar métricas anónimas"]
        // Si una pasada anterior lo dejó activado, se desactiva primero (eso no pide nada).
        if (envio.value as? String) == "1" { pulsar(envio, enX: 0.92) }
        pulsar(envio, enX: 0.92)  // el interruptor, a la derecha de la fila
        esperar(app.navigationBars["Enviar métricas"], "consentimiento")
        auditar(app, "Consentimiento de métricas" + sufijo)
        // Se acepta: la pantalla de evaluación lo necesita para leer los escenarios. Con letra AX5
        // el texto informativo es muy largo y el botón queda a más de seis deslizamientos.
        let aceptar = app.buttons["Aceptar y activar el envío"]
        for _ in 0..<30 where !(aceptar.exists && aceptar.isHittable) { app.swipeUp() }
        pulsar(aceptar)
        pulsar(enlace(app, "Privacidad de la cuenta"))
        esperar(app.navigationBars["Privacidad de la cuenta"], "texto informativo")
        auditar(app, "Texto informativo de la cuenta" + sufijo)
        volver(app)
        volver(app)

        // Evaluación (D17): solo con el modo de pruebas. Lee los escenarios de la API local (los de
        // ejemplo de plataforma.ejemplo o cualquiera creado con plataforma.escenarios).
        pulsar(app.switches["Modo de pruebas"], enX: 0.92)
        pulsar(enlace(app, "Evaluación"))
        esperar(app.navigationBars["Evaluación"], "evaluación")
        let ninguno = app.buttons["Ninguno (uso normal)"]
        buscar(ninguno, "lista de escenarios")
        auditar(app, "Evaluación, arriba" + sufijo)
        app.swipeUp()
        auditar(app, "Evaluación, desplazada" + sufijo)
        app.swipeDown()
        // Elegir uno lo marca y Ajustes lo muestra como valor de «Evaluación»; después se quita.
        // Solo los botones del formulario: detrás de la hoja está el panel del modo de pruebas.
        let escenarios = app.collectionViews.buttons.allElementsBoundByIndex.filter {
            $0.frame.minY > ninguno.frame.minY && $0.label != "Preparar la exportación"
        }
        if let elegido = escenarios.first {
            let nombre = elegido.label
            pulsar(elegido)
            XCTAssertTrue(elegido.isSelected, "escenario marcado")
            volver(app)
            buscar(enlace(app, "Evaluación"), "fila de evaluación")
            XCTAssertTrue(enlace(app, "Evaluación").label.contains(nombre), "Ajustes muestra el escenario: \(nombre)")
            pulsar(enlace(app, "Evaluación"))
            pulsar(app.buttons["Ninguno (uso normal)"])
        } else {
            XCTFail("La API local no tiene escenarios")
        }
        volver(app)
        pulsar(app.switches["Modo de pruebas"], enX: 0.92)

        pulsar(enlace(app, "Cuenta"))
        esperar(app.navigationBars["Cuenta"], "cuenta abierta")
        auditar(app, "Cuenta abierta" + sufijo)
        pulsar(app.buttons["Borrar la cuenta"])
        esperar(app.alerts.firstMatch, "confirmación de borrado")
        pulsar(app.alerts.buttons["Borrar para siempre"])
        // Sin sesión, la app repite la bienvenida desde el principio (2026-12-02).
        esperar(app.staticTexts["Paso 1 de 5. Esto es Rastro"], "vuelta a la bienvenida completa", 15)
        auditar(app, "Bienvenida 1 · tras borrar la cuenta" + sufijo)
    }

    // MARK: - Auditoría

    /// Incidencias aceptadas: fragmento del nombre de la pantalla ("*" = todas), tipo, fragmento del elemento y de la descripción
    /// ("" = cualquiera) y motivo. Solo falsos positivos comprobados (app/AUDITORIA_ACCESIBILIDAD.md).
    static let aceptadas: [(pantalla: String, tipo: XCUIAccessibilityAuditType, elemento: String, descripcion: String, motivo: String)] = [
        ("*", .dynamicType, "", "partially unsupported",
         "Textos y controles estándar de SwiftUI que sí escalan: la pasada AX5 lo comprueba (capturas) y no encuentra texto recortado"),
        ("Cuenta abierta", .sufficientElementDescription, "@ejemplo.com", "",
         "El texto es la dirección de correo de la cuenta: es el contenido, no una etiqueta que mejorar"),
        ("cuenta, crear (AX5)", .contrast, "", "",
         "Con letra AX5 la prueba desplaza el formulario y el primer párrafo queda medio oculto bajo la cabecera (captura)"),
        ("iniciar sesión con error (AX5)", .contrast, "", "",
         "Con letra AX5 la prueba desplaza el formulario y el primer párrafo queda medio oculto bajo la cabecera (captura)"),
        ("Bienvenida 4 · cuenta", .contrast, "Para usar Rastro necesitas una cuenta", "",
         "Subtítulo del paso de la cuenta: medido en la captura de la auditoría da 11,1:1 (#C3C9DD sobre #0F1421) y el mismo estilo pasa en los demás pasos; el motor lo marca solo tras pulsar un botón del formulario (2026-12-03)"),
        ("Mis objetos (AX5)", .contrast, "Aún no has guardado", "",
         "Fila fuera de la pantalla, bajo el borde inferior; desplazada a la vista («Mis objetos, desplazada (AX5)») pasa la auditoría"),
        ("Evaluación, arriba", .contrast, "Fichero JSON", "",
         "Pie de la última sección, bajo el desenfoque del borde inferior de iOS 26; desplazado a la vista («Evaluación, desplazada») pasa la auditoría"),
        ("Evaluación, desplazada", .contrast, "", "",
         "Al desplazar, la primera sección queda bajo el desenfoque de la barra de navegación de iOS 26 (captura); sin desplazar, las mismas filas pasan la auditoría («Evaluación, arriba»)"),
        ("Privacidad", .contrast, "·Métricas·", "",
         "Primer encabezado, bajo el desenfoque del borde de la barra de navegación de iOS 26; su color da 7,5:1 sobre el fondo"),
    ]

    private func auditar(_ app: XCUIApplication, _ pantalla: String) {
        // Deja terminar animaciones y anuncios antes de auditar.
        _ = app.wait(for: .runningForeground, timeout: 2)
        Thread.sleep(forTimeInterval: 0.8)
        let captura = XCTAttachment(screenshot: app.screenshot())
        captura.name = pantalla
        captura.lifetime = .keepAlways
        add(captura)
        do {
            try app.performAccessibilityAudit(for: .all) { incidencia in
                let elemento = incidencia.element.map { "\($0.elementType.rawValue)·\($0.label)·\($0.identifier)·\(Int($0.frame.minX)),\(Int($0.frame.minY)),\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "-"
                let aceptada = Self.aceptadas.first {
                    ($0.pantalla == "*" || pantalla.contains($0.pantalla)) && $0.tipo == incidencia.auditType
                        && ($0.elemento.isEmpty || elemento.contains($0.elemento))
                        && ($0.descripcion.isEmpty || incidencia.compactDescription.contains($0.descripcion))
                }
                print("AUDITORIA|\(pantalla)|\(Self.nombre(incidencia.auditType))|\(aceptada == nil ? "FALLO" : "aceptada")|\(elemento)|\(incidencia.compactDescription)|\(incidencia.detailedDescription)")
                return aceptada != nil
            }
        } catch {
            XCTFail("\(pantalla): \(error.localizedDescription)")
        }
    }

    static func nombre(_ tipo: XCUIAccessibilityAuditType) -> String {
        switch tipo {
        case .contrast: return "contraste"
        case .elementDetection: return "deteccion"
        case .hitRegion: return "zona-tactil"
        case .sufficientElementDescription: return "descripcion"
        case .dynamicType: return "dynamic-type"
        case .textClipped: return "texto-recortado"
        case .trait: return "rasgo"
        default: return "otro(\(tipo.rawValue))"
        }
    }

    // MARK: - Utilidades

    private func apiDisponible() -> Bool {
        guard let url = URL(string: Self.plataforma + "/v1/salud") else { return false }
        let hecho = expectation(description: "salud")
        var ok = false
        URLSession.shared.dataTask(with: url) { _, respuesta, _ in
            ok = (respuesta as? HTTPURLResponse)?.statusCode == 200
            hecho.fulfill()
        }.resume()
        wait(for: [hecho], timeout: 5)
        return ok
    }

    private func crearCuentaPorLaAPI(email: String, contrasena: String) -> Bool {
        guard let url = URL(string: Self.plataforma + "/v1/cuentas") else { return false }
        var peticion = URLRequest(url: url)
        peticion.httpMethod = "POST"
        peticion.setValue("application/json", forHTTPHeaderField: "Content-Type")
        peticion.httpBody = try? JSONSerialization.data(withJSONObject: ["email": email, "contrasena": contrasena])
        let hecho = expectation(description: "alta")
        var ok = false
        URLSession.shared.dataTask(with: peticion) { _, respuesta, _ in
            ok = (respuesta as? HTTPURLResponse)?.statusCode == 201
            hecho.fulfill()
        }.resume()
        wait(for: [hecho], timeout: 10)
        return ok
    }

    /// El botón de enviar, que está debajo del selector con el mismo texto: el más bajo de los dos.
    private func botonDelFormulario(_ app: XCUIApplication, _ texto: String) -> XCUIElement {
        let candidatos = app.buttons.matching(NSPredicate(format: "label == %@", texto))
        for _ in 0..<6 where candidatos.count < 2 { app.swipeUp() }
        return candidatos.allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY } ?? candidatos.firstMatch
    }

    /// Opción del selector de la cuenta: segmento con letra normal, fila con letra de accesibilidad.
    private func opcion(_ app: XCUIApplication, _ texto: String) -> XCUIElement {
        let segmento = app.segmentedControls.buttons[texto]
        return segmento.waitForExistence(timeout: 2) ? segmento : app.buttons.matching(NSPredicate(format: "label == %@", texto)).firstMatch
    }

    /// Como `esperar`, pero desplazando el formulario (sus filas se crean al llegar a la vista).
    private func buscar(_ elemento: XCUIElement, _ que: String, file: StaticString = #filePath, line: UInt = #line) {
        if elemento.waitForExistence(timeout: 3) { return }
        for _ in 0..<6 where !elemento.exists { XCUIApplication().swipeUp() }
        for _ in 0..<10 where !elemento.exists { XCUIApplication().swipeDown() }
        if !elemento.exists { XCTFail("No aparece: \(que)", file: file, line: line) }
    }

    private func esperar(_ elemento: XCUIElement, _ que: String, _ segundos: TimeInterval = 10,
                         file: StaticString = #filePath, line: UInt = #line) {
        if !elemento.waitForExistence(timeout: segundos) {
            XCTFail("No aparece: \(que)", file: file, line: line)
        }
    }

    /// Pulsa un elemento; si no está a la vista (los formularios crean las filas al desplazarse,
    /// sobre todo con letra AX5), desliza hacia arriba hasta encontrarlo.
    private func pulsar(_ elemento: XCUIElement, enX: CGFloat? = nil, file: StaticString = #filePath, line: UInt = #line) {
        _ = elemento.waitForExistence(timeout: 3)
        // Con letra AX5 el formulario de la cuenta mide más de tres pantallas.
        for _ in 0..<12 where !(elemento.exists && elemento.isHittable) { XCUIApplication().swipeUp() }
        for _ in 0..<10 where !(elemento.exists && elemento.isHittable) { XCUIApplication().swipeDown() }
        guard elemento.exists, elemento.isHittable else {
            XCTFail("No se puede pulsar: \(elemento.description)", file: file, line: line)
            return
        }
        if let enX {
            elemento.coordinate(withNormalizedOffset: CGVector(dx: enX, dy: 0.5)).tap()
        } else {
            elemento.tap()
        }
    }

    /// Enlace de un formulario cuyo texto empieza por `texto` (algunos llevan valor: «Mis objetos, 0»).
    private func enlace(_ app: XCUIApplication, _ texto: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", texto, texto + ",")).firstMatch
    }

    private func volver(_ app: XCUIApplication) {
        let atras = app.navigationBars.buttons.element(boundBy: 0)
        pulsar(atras)
    }

    /// Tras entrar, iOS ofrece guardar la contraseña en el llavero: se rechaza.
    private func cerrarGuardarContrasena(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Se repite hasta que desaparezca: con letra AX5 el primer toque a veces llega durante la animación.
        let fin = Date().addingTimeInterval(12)
        var visto = false
        while Date() < fin {
            let boton = [app, springboard].flatMap { o in ["Not Now", "Ahora no"].map { o.buttons[$0] } }.first { $0.exists }
            if let boton {
                visto = true
                if boton.isHittable { boton.tap() }
            } else if visto {
                return
            }
            Thread.sleep(forTimeInterval: 1)
        }
    }

    /// Diálogos de permisos de iOS (cámara, micrófono, reconocimiento de voz).
    private func aceptarAvisosDelSistema(_ app: XCUIApplication) {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let fin = Date().addingTimeInterval(20)
        while Date() < fin {
            if app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Permisos concedidos' OR label BEGINSWITH 'Falta permiso'")).firstMatch.exists {
                return
            }
            let alerta = springboard.alerts.firstMatch
            if alerta.waitForExistence(timeout: 1) {
                for texto in ["Permitir", "Allow", "OK", "Aceptar"] where alerta.buttons[texto].exists {
                    alerta.buttons[texto].tap()
                    break
                }
            }
        }
    }
}
