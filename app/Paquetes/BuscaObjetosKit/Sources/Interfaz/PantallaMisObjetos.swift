// TFG — Grado en Ingeniería Informática, UNIR (Universidad Internacional de La Rioja)
// Autor: Javier Sigüenza · SPDX-License-Identifier: AGPL-3.0-only
//
// Vocabulario personal (RF-15, RF-19; D13): lista de los objetos del usuario y formulario para crear,
// cambiar o borrar uno. Sigue app/GUIA_INTERACCION.md §5. Se puede dictar todo con el teclado de iOS;
// sin escribir, «guárdalo como…» durante una búsqueda hace lo mismo.

import Consulta
import Datos
import Nucleo
import SwiftUI
import Translation

struct PantallaMisObjetos: View {
    let vocabulario: GestorDeVocabulario
    let diccionario: DiccionarioDeConsultas

    var body: some View {
        let extractor = ExtractorDeObjetoES(diccionario: diccionario)
        FormularioRastro {
            Section {
                NavigationLink("Añadir un objeto") {
                    FormularioDeObjeto(vocabulario: vocabulario, extractor: extractor, objeto: nil)
                }
            } footer: {
                Text("También puedes buscarlo describiéndolo y decir: guárdalo como, y el nombre. Por ejemplo: guárdalo como mis gafas de leer.")
                    .textoDeApoyo()
            }

            Section {
                ForEach(vocabulario.objetos) { objeto in
                    NavigationLink {
                        FormularioDeObjeto(vocabulario: vocabulario, extractor: extractor, objeto: objeto)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(objeto.alias)
                            descripcion(objeto).font(.footnote)
                        }
                    }
                }
                if vocabulario.objetos.isEmpty { Text("Aún no has guardado ningún objeto.") }
            } header: {
                Text("Mis objetos")
                    .textoDeApoyo()
            } footer: {
                if let aviso = vocabulario.aviso, !vocabulario.objetos.isEmpty || vocabulario.pendienteDeSubir { Text(aviso).textoDeApoyo() }
            }
        }
        .navigationTitle("Mis objetos")
        .task { await vocabulario.sincronizar() }
    }
}

/// La consulta está en inglés: se marca el idioma para que VoiceOver la pronuncie bien.
@MainActor
private func descripcion(_ objeto: ObjetoPersonal) -> Text {
    var ingles = AttributedString(objeto.descripcionEn)
    ingles.languageIdentifier = "en-US"
    return Text(AttributedString("Se busca como: ") + ingles)
}

private struct FormularioDeObjeto: View {
    enum Campo { case nombre, descripcion, error }

    let vocabulario: GestorDeVocabulario
    let extractor: ExtractorDeObjetoES
    /// nil = objeto nuevo.
    let objeto: ObjetoPersonal?
    @State private var nombre: String
    @State private var comoEs = ""
    @State private var error: String?
    @State private var ocupado = false
    @State private var confirmandoBorrado = false
    @State private var descarga: TranslationSession.Configuration?
    @FocusState private var foco: Campo?
    @AccessibilityFocusState private var focoAccesible: Campo?
    @Environment(\.dismiss) private var cerrar

    init(vocabulario: GestorDeVocabulario, extractor: ExtractorDeObjetoES, objeto: ObjetoPersonal?) {
        self.vocabulario = vocabulario
        self.extractor = extractor
        self.objeto = objeto
        _nombre = State(initialValue: objeto?.alias ?? "")
    }

    var body: some View {
        FormularioRastro {
            Section {
                TextField("Nombre", text: $nombre)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.next)
                    .focused($foco, equals: .nombre)
                    .onSubmit { foco = .descripcion }
                    .accessibilityHint("Como lo llamas tú, por ejemplo: mis gafas de leer")
                TextField(objeto == nil ? "Cómo es" : "Cómo es, si quieres cambiarlo", text: $comoEs)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .submitLabel(.done)
                    .focused($foco, equals: .descripcion)
                    .onSubmit { guardar() }
                    .accessibilityHint("Qué es y cómo es, por ejemplo: gafas negras de metal")
            } footer: {
                Group {
                    VStack(alignment: .leading) {
                        Text("Primero qué es y después cómo es: color, tamaño, forma o material. Por ejemplo: gafas negras de metal.")
                        if let objeto { descripcion(objeto) }
                    }
                }
                .textoDeApoyo()
            }

            if let error {
                Section {
                    MensajeDeError(texto: error)
                        .accessibilityFocused($focoAccesible, equals: .error)
                }
            }

            Section {
                Button(ocupado ? "Un momento…" : "Guardar") { guardar() }
                    .font(.headline)
                    .disabled(ocupado)
            } footer: {
                Text("El nombre y la descripción se guardan en tu cuenta para tenerlos en otro iPhone. Puedes borrarlos cuando quieras.")
                    .textoDeApoyo()
            }

            if objeto != nil {
                Section {
                    Button(role: .destructive) { confirmandoBorrado = true } label: {
                        Text("Borrar este objeto").foregroundStyle(Estilo.error)
                    }
                        .disabled(ocupado)
                }
            }
        }
        .navigationTitle(objeto == nil ? "Añadir un objeto" : "Cambiar el objeto")
        .navigationBarTitleDisplayMode(.inline)
        .alert("¿Borrar \(objeto?.alias ?? "")?", isPresented: $confirmandoBorrado) {
            Button("Borrar", role: .destructive) { borrar() }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("Se borrará también de tu cuenta.")
        }
        // Descarga única de la traducción (D06), si la descripción no está en el diccionario.
        .translationTask(descarga) { sesion in
            try? await sesion.prepareTranslation()
            descarga = nil
            if await TraductorApple.idiomasInstalados() {
                guardar()
            } else {
                fallar("No se ha descargado la traducción. Descríbelo con un objeto que ya conozca.")
            }
        }
    }

    private func guardar() {
        guard !ocupado else { return }
        foco = nil
        error = nil
        if let e = extractor.errorDeAlias(nombre) { fallar(e); return }
        let descripcion = ObjetoPersonal.limpiar(comoEs)
        if descripcion.isEmpty {
            guard let objeto else { fallar("Escribe cómo es el objeto."); return }
            terminar(con: objeto.descripcionEn, sinTraducir: [])
            return
        }
        ocupado = true
        anunciar("Un momento")
        Task {
            defer { ocupado = false }
            do {
                let r = try await PreparadorDeObjetoPersonal.traducir(descripcion, extractor: extractor, traductor: TraductorApple())
                terminar(con: r.ingles, sinTraducir: r.sinTraducir)
            } catch TraductorApple.Error.idiomaNoDescargado {
                descarga = TranslationSession.Configuration(source: TraductorApple.origen, target: TraductorApple.destino)
            } catch {
                fallar((error as? LocalizedError)?.errorDescription ?? "No he podido traducir la descripción.")
            }
        }
    }

    private func terminar(con ingles: String, sinTraducir: [String]) {
        if let e = vocabulario.guardar(ObjetoPersonal(id: objeto?.id ?? UUID(), alias: nombre, descripcionEn: ingles)) {
            fallar(e)
            return
        }
        anunciar(sinTraducir.isEmpty ? "Guardado" : "Guardado. No he entendido \(sinTraducir.joined(separator: " ")); se buscará sin ese detalle.")
        cerrar()
    }

    private func borrar() {
        guard let objeto else { return }
        if let e = vocabulario.borrar(objeto.id) { fallar(e); return }
        anunciar("Borrado")
        cerrar()
    }

    private func fallar(_ texto: String) {
        error = texto
        anunciar("Error: " + texto)
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            focoAccesible = .error
        }
    }
}
