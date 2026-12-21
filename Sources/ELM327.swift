import Foundation
import CoreBluetooth

struct ErrorOBD: LocalizedError {
    let mensaje: String
    var errorDescription: String? { mensaje }
}

@MainActor
final class ELM327: NSObject, ObservableObject {
    @Published var dispositivos: [CBPeripheral] = []
    @Published var conectado = false
    @Published var estado = "Desconectado"
    @Published var esCAN = true

    private var central: CBCentralManager!
    private var periferico: CBPeripheral?
    private var escritura: CBCharacteristic?
    private var notificacion: CBCharacteristic?
    private var buffer = ""
    private var espera: CheckedContinuation<String, Error>?
    private var ocupado = false
    private var turno = 0
    private var iniciando = false

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    func buscar() {
        guard central.state == .poweredOn else { estado = "Activa el Bluetooth y da permiso a la app"; return }
        dispositivos = []
        estado = "Buscando..."
        central.scanForPeripherals(withServices: nil)
    }

    func conectar(_ p: CBPeripheral) {
        central.stopScan()
        if let anterior = periferico { central.cancelPeripheralConnection(anterior) }
        periferico = p
        escritura = nil
        notificacion = nil
        iniciando = false
        p.delegate = self
        estado = "Conectando..."
        central.connect(p)
    }

    func desconectar() {
        if let p = periferico { central.cancelPeripheralConnection(p) }
    }

    /// Envia un comando y espera el simbolo '>' del ELM327. Solo uno a la vez.
    func enviar(_ comando: String, segundos: Double = 5) async throws -> String {
        while ocupado { try await Task.sleep(nanoseconds: 50_000_000) }
        guard let p = periferico, let c = escritura else { throw ErrorOBD(mensaje: "Sin conexion") }
        ocupado = true
        defer { ocupado = false }
        buffer = ""
        turno += 1
        let miTurno = turno
        return try await withCheckedThrowingContinuation { cont in
            espera = cont
            let tipo: CBCharacteristicWriteType = c.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            p.writeValue(Data((comando + "\r").utf8), for: c, type: tipo)
            Task {
                try? await Task.sleep(nanoseconds: UInt64(segundos * 1_000_000_000))
                if miTurno == turno { terminar(.failure(ErrorOBD(mensaje: "El adaptador no respondio a \(comando)"))) }
            }
        }
    }

    private func terminar(_ r: Result<String, Error>) {
        let c = espera
        espera = nil
        c?.resume(with: r)
    }

    private func iniciar() async {
        do {
            estado = "Iniciando adaptador..."
            _ = try await enviar("ATZ", segundos: 8)
            for cmd in ["ATE0", "ATL0", "ATS0", "ATH0", "ATSP0"] { _ = try await enviar(cmd) }
            let r = try await enviar("0100", segundos: 15)
            guard r.contains("4100") else { throw ErrorOBD(mensaje: "No hay respuesta del carro. Pon la llave en ON") }
            // ATDPN devuelve por ejemplo "A6"; del 6 en adelante es CAN
            let proto = try await enviar("ATDPN").trimmingCharacters(in: .whitespacesAndNewlines)
            esCAN = "6789ABC".contains(proto.last ?? "6")
            conectado = true
            estado = "Conectado"
        } catch {
            estado = error.localizedDescription
            desconectar()
        }
    }
}

extension ELM327: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {}

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        MainActor.assumeIsolated {
            if p.name != nil && !dispositivos.contains(p) { dispositivos.append(p) }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        p.discoverServices(nil)
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated { estado = "No se pudo conectar" }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            guard p == periferico else { return }
            if conectado { estado = "Desconectado" }
            conectado = false
            periferico = nil
            terminar(.failure(ErrorOBD(mensaje: "Se perdio la conexion")))
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] { p.discoverCharacteristics(nil, for: s) }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        MainActor.assumeIsolated {
            guard escritura == nil else { return }
            let cs = s.characteristics ?? []
            // El canal serie es un servicio que tiene a la vez escritura y notificacion
            guard let n = cs.first(where: { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }),
                  let w = cs.first(where: { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) })
            else { return }
            notificacion = n
            escritura = w
            p.setNotifyValue(true, for: n)
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard c == notificacion, c.isNotifying, !iniciando else { return }
            iniciando = true
            Task { await iniciar() }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        MainActor.assumeIsolated {
            guard let d = c.value else { return }
            buffer += String(decoding: d, as: UTF8.self)
            if buffer.contains(">") {
                terminar(.success(buffer.replacingOccurrences(of: ">", with: "")))
                buffer = ""
            }
        }
    }
}
