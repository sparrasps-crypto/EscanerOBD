import SwiftUI

@main
struct EscanerApp: App {
    @StateObject private var elm = ELM327()
    var body: some Scene {
        WindowGroup {
            Group {
                if elm.conectado {
                    TabView {
                        DatosView().tabItem { Label("Datos", systemImage: "gauge") }
                        FallasView().tabItem { Label("Fallas", systemImage: "exclamationmark.triangle") }
                        SonicView().tabItem { Label("Sonic", systemImage: "fanblades") }
                        TerminalView().tabItem { Label("Terminal", systemImage: "terminal") }
                    }
                } else {
                    ConexionView()
                }
            }
            .environmentObject(elm)
        }
    }
}

struct ConexionView: View {
    @EnvironmentObject var elm: ELM327
    var body: some View {
        NavigationStack {
            List {
                Section { Text(elm.estado) }
                Section("Dispositivos (suele llamarse OBDII, Vlink o IOS-Vlink)") {
                    ForEach(elm.dispositivos, id: \.identifier) { p in
                        Button(p.name ?? "Sin nombre") { elm.conectar(p) }
                    }
                }
            }
            .navigationTitle("Escaner OBD")
            .toolbar { Button("Buscar") { elm.buscar() } }
        }
    }
}

struct DatosView: View {
    @EnvironmentObject var elm: ELM327
    @State private var rpm = "--"
    @State private var velocidad = "--"
    @State private var temperatura = "--"
    @State private var acelerador = "--"
    @State private var voltaje = "--"

    var body: some View {
        NavigationStack {
            List {
                fila("RPM", rpm)
                fila("Velocidad (km/h)", velocidad)
                fila("Refrigerante (°C)", temperatura)
                fila("Acelerador (%)", acelerador)
                fila("Voltaje", voltaje)
                Button("Desconectar", role: .destructive) { elm.desconectar() }
            }
            .navigationTitle("En vivo")
            .task { await leer() }
        }
    }

    func fila(_ nombre: String, _ valor: String) -> some View {
        HStack {
            Text(nombre)
            Spacer()
            Text(valor).font(.title.monospacedDigit())
        }
    }

    func dato(_ pid: String) async -> [UInt8]? {
        guard let r = try? await elm.enviar("01" + pid) else { return nil }
        return Decodificador.pid(r, pid)
    }

    func leer() async {
        while !Task.isCancelled && elm.conectado {
            if let d = await dato("0C"), d.count >= 2 { rpm = "\((Int(d[0]) * 256 + Int(d[1])) / 4)" }
            if let d = await dato("0D"), let a = d.first { velocidad = "\(a)" }
            if let d = await dato("05"), let a = d.first { temperatura = "\(Int(a) - 40)" }
            if let d = await dato("11"), let a = d.first { acelerador = "\(Int(a) * 100 / 255)" }
            if let v = try? await elm.enviar("ATRV") { voltaje = v.trimmingCharacters(in: .whitespacesAndNewlines) }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }
}

struct FallasView: View {
    @EnvironmentObject var elm: ELM327
    @State private var guardados: [String] = []
    @State private var pendientes: [String] = []
    @State private var mensaje = "Toca Leer códigos"
    @State private var confirmar = false

    var body: some View {
        NavigationStack {
            List {
                Section { Text(mensaje) }
                if !guardados.isEmpty { seccion("Guardados", guardados) }
                if !pendientes.isEmpty { seccion("Pendientes", pendientes) }
                Section {
                    Button("Leer códigos") { Task { await leer() } }
                    Button("Borrar códigos", role: .destructive) { confirmar = true }
                }
            }
            .navigationTitle("Fallas")
            .confirmationDialog("Se borran los códigos y los monitores de emisiones. Hazlo con llave en ON y motor apagado.",
                                isPresented: $confirmar, titleVisibility: .visible) {
                Button("Borrar", role: .destructive) { Task { await borrar() } }
            }
        }
    }

    func seccion(_ titulo: String, _ codigos: [String]) -> some View {
        Section(titulo) {
            ForEach(codigos, id: \.self) { c in
                Link("\(c)  (buscar)", destination: URL(string: "https://www.google.com/search?q=codigo+OBD+\(c)")!)
            }
        }
    }

    func leer() async {
        do {
            mensaje = "Leyendo..."
            let r3 = try await elm.enviar("03", segundos: 10)
            let r7 = try await elm.enviar("07", segundos: 10)
            guardados = Decodificador.codigos(r3, prefijo: "43", can: elm.esCAN)
            pendientes = Decodificador.codigos(r7, prefijo: "47", can: elm.esCAN)
            if !r3.contains("43") { mensaje = "No se pudo leer: \(r3)" }
            else if guardados.isEmpty && pendientes.isEmpty { mensaje = "Sin códigos de falla" }
            else { mensaje = "Lectura completa" }
        } catch { mensaje = error.localizedDescription }
    }

    func borrar() async {
        do {
            let r = try await elm.enviar("04", segundos: 10)
            if r.contains("44") {
                guardados = []
                pendientes = []
                mensaje = "Códigos borrados"
            } else { mensaje = "El carro no aceptó el borrado" }
        } catch { mensaje = error.localizedDescription }
    }
}

struct TerminalView: View {
    @EnvironmentObject var elm: ELM327
    @State private var comando = ""
    @State private var registro = ""

    var body: some View {
        NavigationStack {
            VStack {
                Text("EXPERIMENTAL: seguros (no confirmado en Sonic). Estacionado y motor apagado.")
                    .font(.footnote)
                HStack {
                    Button("Poner seguros") { seguro("AE100202000000", apagar: "AE100200000000") }
                    Spacer()
                    Button("Quitar (conductor)") { seguro("AE100000020200", apagar: "AE100000020000") }
                }
                .buttonStyle(.bordered)
                ScrollView {
                    Text(registro)
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack {
                    TextField("Comando, ej. 06A2", text: $comando)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .onSubmit { enviar() }
                    Button("Enviar") { enviar() }
                }
            }
            .padding()
            .navigationTitle("Terminal")
        }
    }

    // Control de dispositivo GM (AE) al BCM (241). Comandos publicados en gmtnation.com
    // para un vehiculo no especificado. Siempre se apaga la salida y se regresa a modo normal.
    func seguro(_ encender: String, apagar: String) {
        Task {
            for c in ["ATSH241", "ATCRA641", encender, apagar, "20", "ATAR", "ATSH7DF"] {
                do {
                    let r = try await elm.enviar(c)
                    registro += "> \(c)  \(r.trimmingCharacters(in: .whitespacesAndNewlines))\n"
                } catch {
                    registro += "> \(c)  \(error.localizedDescription)\n"
                }
                if c == encender { try? await Task.sleep(nanoseconds: 500_000_000) }
            }
        }
    }

    func enviar() {
        let c = comando.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty else { return }
        comando = ""
        Task {
            do {
                let r = try await elm.enviar(c, segundos: 10)
                registro += "> \(c)\n\(r.replacingOccurrences(of: "\r", with: "\n"))\n"
            } catch {
                registro += "> \(c)\n\(error.localizedDescription)\n"
            }
        }
    }
}

// Identificadores de GM tomados de OBDb (github.com/OBDb/Chevrolet-Sonic), licencia CC BY-SA 4.0.
// Solo lectura (servicio 22). Sin confirmar en el Sonic 1.8 2012.
struct SonicView: View {
    @EnvironmentObject var elm: ELM327
    @State private var valores: [String: String] = [:]

    let lista: [(nombre: String, pid: String)] = [
        ("Abanico, comando %", "3812"),
        ("Motor del abanico, comando %", "13AF"),
        ("Misfire actual cil. 1", "1206"),
        ("Misfire actual cil. 2", "1205"),
        ("Misfire actual cil. 3", "1207"),
        ("Misfire actual cil. 4", "1208"),
        ("Historial cil. 1", "1201"),
        ("Historial cil. 2", "1202"),
        ("Historial cil. 3", "1203"),
        ("Historial cil. 4", "1204")
    ]

    var body: some View {
        NavigationStack {
            List {
                ForEach(lista, id: \.pid) { d in
                    HStack {
                        Text(d.nombre)
                        Spacer()
                        Text(valores[d.pid] ?? "--").monospacedDigit()
                    }
                }
            }
            .navigationTitle("Sonic (GM)")
            .task { await leer() }
        }
    }

    func leer() async {
        // Dirigir las peticiones a la computadora del motor y restaurar al salir
        _ = try? await elm.enviar("ATSH7E0")
        while !Task.isCancelled && elm.conectado {
            for d in lista {
                if Task.isCancelled { break }
                guard let r = try? await elm.enviar("22" + d.pid) else { continue }
                guard let l = Decodificador.lineas(r).first(where: { $0.hasPrefix("62" + d.pid) }) else {
                    valores[d.pid] = "No disponible"
                    continue
                }
                let b = Decodificador.bytes(l.dropFirst(6))
                if b.isEmpty { continue }
                var n = b.reduce(0) { $0 * 256 + Int($1) }
                if d.pid == "3812" || d.pid == "13AF" { n = n * 100 / 255 }
                valores[d.pid] = "\(n)"
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
        }
        _ = try? await elm.enviar("ATSH7DF")
    }
}
