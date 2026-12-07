// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Textos informativos de protección de datos (RNF-10, art. 13 del RGPD; D16). Dos capas, como
// recomiendan las autoridades de protección de datos: un resumen corto junto al botón que inicia el
// tratamiento (crear la cuenta, activar el envío de métricas) y el texto completo un toque más allá.
// Viven aquí, y no en las vistas, para que las pruebas comprueben que cada texto tiene todo lo que
// pide el artículo 13 y para que la memoria (apartado 4.1.5) los cite desde una única fuente.

import Foundation

/// Un apartado del texto informativo: título corto (VoiceOver lo anuncia como encabezado) y cuerpo.
public struct ApartadoInformativo: Equatable, Sendable, Identifiable {
    public let titulo: String
    public let cuerpo: String
    public var id: String { titulo }
}

public enum TextoDePrivacidad {
    /// Versión de los textos. Se guarda con el consentimiento de las métricas (art. 7.1: poder
    /// demostrar a qué se consintió). Cambiarla si cambia lo que dicen.
    public static let version = "2026-12-07"

    public static let responsable = "Javier Sigüenza"
    public static let contacto = "javier.s.moreno93@gmail.com"

    // MARK: - Primera capa

    /// Junto al botón «Crear cuenta».
    public static let resumenDeLaCuenta = """
        Responsable: \(responsable), autor de esta app (Trabajo Fin de Grado, UNIR). Se guardan tu correo, \
        un resumen de la contraseña, tus preferencias y Mis objetos para darte el servicio, hasta que borres \
        la cuenta. El servidor está en la Unión Europea (OVHcloud) y el tráfico pasa por Cloudflare. \
        Puedes borrar la cuenta desde la app. Más detalles en Información sobre privacidad.
        """

    /// En la confirmación de «Enviar métricas anónimas».
    public static let resumenDeLasMetricas = """
        Si lo activas, cada búsqueda envía al servidor de \(responsable) el objeto buscado (solo si es del \
        diccionario), el resultado, la duración y los tiempos de cada paso, con un identificador aleatorio \
        de este teléfono que no está ligado a tu cuenta. Nunca imágenes, sonido ni ubicación. Sirve para \
        evaluar la app y se borra al cerrar la evaluación del trabajo. Puedes desactivarlo o borrar tus \
        métricas cuando quieras.
        """

    // MARK: - Segunda capa

    public static var cuenta: [ApartadoInformativo] {
        [
            ApartadoInformativo(titulo: "Quién trata tus datos", cuerpo: """
                \(responsable), autor de esta aplicación, desarrollada como Trabajo Fin de Grado del Grado en \
                Ingeniería Informática de la Universidad Internacional de La Rioja (UNIR). Contacto: \(contacto).
                """),
            ApartadoInformativo(titulo: "Qué no sale del teléfono", cuerpo: """
                Las imágenes de la cámara, la profundidad, tu voz y lo que dices, las búsquedas que haces y su \
                resultado. Todo eso se procesa en el iPhone y no se envía a ningún sitio.
                """),
            ApartadoInformativo(titulo: "Qué guarda la cuenta y para qué", cuerpo: """
                Tu correo electrónico, un resumen de la contraseña calculado con Argon2id (la contraseña no se \
                guarda) y las sesiones abiertas, para identificarte. Tus preferencias de voz, sonido y vibración \
                y los objetos que guardes en Mis objetos (nombre y descripción), para recuperarlos en otro \
                iPhone. No se pide nombre, edad ni nada sobre tu visión.
                """),
            ApartadoInformativo(titulo: "Lo que escribes en Mis objetos", cuerpo: """
                El nombre y la descripción de Mis objetos se guardan tal como los escribes. No incluyas en ellos \
                datos de salud ni otra información personal (por ejemplo, «mi medicación»): describe el objeto \
                por su forma, tamaño, material o color.
                """),
            ApartadoInformativo(titulo: "Por qué se pueden tratar", cuerpo: """
                La cuenta es necesaria para usar la app, así que la base jurídica es la ejecución del servicio \
                que solicitas (artículo 6.1.b del RGPD). La dirección IP de cada conexión se anota en los \
                registros del servidor por seguridad, para limitar los intentos de acceso y diagnosticar \
                fallos (interés legítimo, artículo 6.1.f). Esos registros anotan la hora, la operación pedida \
                y su resultado, nunca tu correo ni tu contraseña. Si un inicio de sesión falla, se anota un \
                código derivado del correo, que no lo muestra y solo sirve para detectar intentos repetidos \
                contra la misma cuenta.
                """),
            ApartadoInformativo(titulo: "Quién más los recibe", cuerpo: """
                Solo dos proveedores, como encargados del tratamiento y por cuenta del responsable: OVHcloud, \
                que aloja el servidor y su copia de seguridad diaria en un centro de datos de la Unión Europea, \
                y Cloudflare, que protege el servidor y por el que pasan todas las conexiones, descifradas a su \
                paso (también el correo y la contraseña al entrar). Cloudflare es una empresa de Estados Unidos \
                adherida al Marco de Privacidad de Datos UE-EE. UU., con cláusulas contractuales tipo como \
                respaldo. Tus datos no se ceden ni se venden a nadie.
                """),
            ApartadoInformativo(titulo: "Cuánto tiempo", cuerpo: """
                La cuenta, tus preferencias y Mis objetos, hasta que los borres o borres la cuenta; las copias \
                de seguridad del servidor los conservan como mucho 14 días más. Las sesiones caducan a los 30 \
                días sin uso. Los registros con la dirección IP se borran antes de 30 días.
                """),
            ApartadoInformativo(titulo: "Tus derechos", cuerpo: """
                Puedes borrar la cuenta y todo lo que contiene desde Ajustes, Cuenta, y cambiar o borrar Mis \
                objetos desde Ajustes, Mis objetos. Para pedir una copia de tus datos, corregirlos, oponerte o \
                limitar su uso, escribe a \(contacto). Si crees que no se han respetado tus derechos, puedes \
                reclamar ante la Agencia Española de Protección de Datos (aepd.es).
                """),
        ]
    }

    public static var metricas: [ApartadoInformativo] {
        [
            ApartadoInformativo(titulo: "Quién trata tus datos", cuerpo: """
                \(responsable), autor de esta aplicación (Trabajo Fin de Grado, UNIR). Contacto: \(contacto).
                """),
            ApartadoInformativo(titulo: "Qué se envía", cuerpo: """
                De cada búsqueda: el objeto buscado, solo si es uno de los objetos del diccionario de la app \
                (lo que describes con tus palabras no se envía nunca); el resultado y la duración; los tiempos \
                de cada paso del análisis; los avisos de obstáculos (tipo y distancia) y las comprobaciones del \
                modelo de visión. Además, el modelo de iPhone y la versión de la app. Nunca imágenes, sonido, \
                texto dictado ni ubicación.
                """),
            ApartadoInformativo(titulo: "Sin relación con tu cuenta", cuerpo: """
                Las métricas van con un identificador aleatorio que se crea en este teléfono la primera vez que \
                se envían. El servidor no guarda ninguna relación entre ese identificador y tu cuenta. Aun así \
                son datos seudónimos, no anónimos, y se tratan como datos personales.
                """),
            ApartadoInformativo(titulo: "Para qué y por qué", cuerpo: """
                Para medir cómo funciona la app (aciertos, tiempos, velocidad del análisis) en la evaluación del \
                Trabajo Fin de Grado. La base jurídica es tu consentimiento (artículo 6.1.a del RGPD). Es \
                voluntario: la app funciona exactamente igual con el envío desactivado.
                """),
            ApartadoInformativo(titulo: "Quién más los recibe", cuerpo: """
                Los mismos encargados del tratamiento que la cuenta: OVHcloud, que aloja el servidor en la Unión \
                Europea, y Cloudflare (Estados Unidos, adherida al Marco de Privacidad de Datos UE-EE. UU.), por \
                el que pasan las conexiones. No se ceden ni se venden a nadie.
                """),
            ApartadoInformativo(titulo: "Cuánto tiempo", cuerpo: """
                Hasta el cierre de la evaluación del trabajo. Entonces se borran del servidor y solo se conservan \
                cifras agregadas por escenario de prueba, sin identificador. Las copias de seguridad las \
                conservan como mucho 14 días más.
                """),
            ApartadoInformativo(titulo: "Tus derechos", cuerpo: """
                Puedes retirar el consentimiento cuando quieras desactivando el envío, tan fácil como activarlo. \
                Borrar mis métricas suprime del servidor todas las enviadas desde este teléfono y las borra \
                también del teléfono. Si borras la app sin hacerlo antes, puede que el identificador se pierda y \
                ya no se puedan localizar desde ella: en todo caso se borran al cerrar la evaluación. Para \
                cualquier otra petición, escribe a \(contacto); también puedes reclamar ante la Agencia \
                Española de Protección de Datos (aepd.es).
                """),
        ]
    }
}
