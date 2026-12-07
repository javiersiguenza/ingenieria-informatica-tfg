// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Pruebas de los textos informativos (RNF-10, D16): cada uno contiene lo que exige el artículo 13
// del RGPD y no promete nada que la app o el servidor no hagan.

import Testing
@testable import Datos

@Suite("Textos informativos de privacidad")
struct TextoDePrivacidadTests {
    static func completo(_ apartados: [ApartadoInformativo]) -> String {
        apartados.map { $0.titulo + "\n" + $0.cuerpo }.joined(separator: "\n")
    }

    /// Art. 13.1 y 13.2: responsable y contacto, finalidad, base jurídica, destinatarios,
    /// transferencias, plazo, derechos y reclamación ante la autoridad de control.
    static let obligatorios = [TextoDePrivacidad.responsable, TextoDePrivacidad.contacto, "artículo 6.1",
                               "OVHcloud", "Cloudflare", "Estados Unidos", "Marco de Privacidad",
                               "14 días", "Agencia Española de Protección de Datos"]

    @Test(arguments: [("cuenta", TextoDePrivacidad.cuenta), ("métricas", TextoDePrivacidad.metricas)])
    func contieneLoQuePideElArticulo13(_ nombre: String, _ apartados: [ApartadoInformativo]) {
        let texto = Self.completo(apartados)
        for elemento in Self.obligatorios {
            #expect(texto.contains(elemento), "Falta «\(elemento)» en el texto de \(nombre)")
        }
        #expect(Set(apartados.map(\.id)).count == apartados.count, "títulos repetidos")
    }

    @Test func laCuentaSeBasaEnElServicioYLasMetricasEnElConsentimiento() {
        #expect(Self.completo(TextoDePrivacidad.cuenta).contains("6.1.b"))
        #expect(!Self.completo(TextoDePrivacidad.cuenta).contains("consentimiento"))
        #expect(Self.completo(TextoDePrivacidad.metricas).contains("consentimiento (artículo 6.1.a"))
    }

    @Test func avisaDeNoEscribirDatosDeSaludEnMisObjetos() {
        #expect(Self.completo(TextoDePrivacidad.cuenta).contains("datos de salud"))
    }

    @Test func losPlazosCoincidenConElServidor() {
        // Registros con IP: borrado a los 28 días (S09); copias: 14 días (S06); refresco: 30 días (S02).
        let cuenta = Self.completo(TextoDePrivacidad.cuenta)
        #expect(cuenta.contains("antes de 30 días"))
        #expect(cuenta.contains("30 días sin uso"))
    }

    @Test func explicaLoQueAnotanLosRegistrosDelServidor() {
        // A05: los registros llevan la IP y, en los inicios fallidos, un seudónimo del correo.
        let cuenta = Self.completo(TextoDePrivacidad.cuenta)
        #expect(cuenta.contains("dirección IP"))
        #expect(cuenta.contains("código derivado del correo"))
        #expect(cuenta.contains("nunca tu correo ni tu contraseña"))
    }

    @Test func losResumenesNombranLoEsencial() {
        for resumen in [TextoDePrivacidad.resumenDeLaCuenta, TextoDePrivacidad.resumenDeLasMetricas] {
            #expect(resumen.contains(TextoDePrivacidad.responsable))
            #expect(resumen.count < 600, "la primera capa debe ser corta")
        }
        #expect(TextoDePrivacidad.resumenDeLasMetricas.contains("no está ligado a tu cuenta"))
        #expect(TextoDePrivacidad.resumenDeLaCuenta.contains("Cloudflare"))
    }
}
