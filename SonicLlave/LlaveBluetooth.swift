import CoreBluetooth
import Foundation

/// Sonic Llave: el iPhone anuncia por Bluetooth LE un service UUID propio.
/// El ESP32 del Sonic escucha ese UUID y asi reconoce este iPhone sin
/// depender del nombre ni de la direccion Bluetooth (que iOS cambia).
///
/// Limite honesto de iOS: con la app en segundo plano, el anuncio va en
/// el "overflow area", sin nombre local y menos frecuente. Debe probarse
/// en mesa con la app minimizada y con la pantalla apagada. La app debe
/// seguir instalada, el Bluetooth encendido y, con AltStore gratis,
/// refrescarse cada 7 dias.
final class LlaveBluetooth: NSObject, ObservableObject, CBPeripheralManagerDelegate {
    /// UUID propio de Sonic Llave. Es el mismo que busca el firmware
    /// v2.2.0 del ESP32. No es una contrasena: solo identifica la app.
    static let serviceUUID = CBUUID(string: "78DCC56E-9D9A-4B89-B325-33D3358AF7C0")
    private static let restoreID = "com.salomon.sonicllave.peripheral"

    @Published private(set) var anunciando = false
    @Published private(set) var estadoTexto = "Preparando Bluetooth..."
    @Published private(set) var bluetoothListo = false

    private var manager: CBPeripheralManager!
    private var quiereAnunciar = true

    override init() {
        super.init()
        // Restauracion de estado: si iOS cierra la app en segundo plano,
        // la puede relanzar para seguir anunciando.
        manager = CBPeripheralManager(
            delegate: self,
            queue: nil,
            options: [CBPeripheralManagerOptionRestoreIdentifierKey: Self.restoreID]
        )
    }

    func iniciar() {
        quiereAnunciar = true
        empezarSiSePuede()
    }

    func detener() {
        quiereAnunciar = false
        manager.stopAdvertising()
        anunciando = false
        estadoTexto = "Detenido. El ESP32 no vera tu iPhone."
    }

    private func empezarSiSePuede() {
        guard manager.state == .poweredOn else {
            bluetoothListo = false
            estadoTexto = textoParaEstado(manager.state)
            return
        }
        bluetoothListo = true
        if manager.isAdvertising {
            anunciando = true
            estadoTexto = "Anunciando SonicLlave. Ya te puede ver el ESP32."
            return
        }
        // Un servicio simple, de solo lectura, para que el anuncio lleve
        // el UUID propio. No guarda ni manda datos personales.
        let caracteristica = CBMutableCharacteristic(
            type: CBUUID(string: "2A29"),
            properties: [.read],
            value: Data("SonicLlave".utf8),
            permissions: [.readable]
        )
        let servicio = CBMutableService(type: Self.serviceUUID, primary: true)
        servicio.characteristics = [caracteristica]
        manager.removeAllServices()
        manager.add(servicio)
        manager.startAdvertising([
            CBAdvertisementDataLocalNameKey: "SonicLlave",
            CBAdvertisementDataServiceUUIDsKey: [Self.serviceUUID]
        ])
    }

    private func textoParaEstado(_ estado: CBManagerState) -> String {
        switch estado {
        case .poweredOff:
            return "Bluetooth apagado. Enciendelo en Ajustes > Bluetooth."
        case .unauthorized:
            return "Falta permiso Bluetooth. Activalo en Ajustes > Sonic Llave > Bluetooth."
        case .unsupported:
            return "Este equipo no soporta Bluetooth LE."
        case .resetting:
            return "Bluetooth reiniciando, espera un momento..."
        case .unknown:
            return "Preparando Bluetooth..."
        case .poweredOn:
            return "Bluetooth listo."
        @unknown default:
            return "Estado Bluetooth desconocido."
        }
    }

    // MARK: - CBPeripheralManagerDelegate

    func peripheralManagerDidUpdateState(_ peripheral: CBPeripheralManager) {
        bluetoothListo = peripheral.state == .poweredOn
        if quiereAnunciar {
            empezarSiSePuede()
        } else {
            estadoTexto = textoParaEstado(peripheral.state)
        }
    }

    func peripheralManagerDidStartAdvertising(
        _ peripheral: CBPeripheralManager, error: Error?
    ) {
        if let error = error {
            anunciando = false
            estadoTexto = "No se pudo anunciar: \(error.localizedDescription)"
        } else {
            anunciando = true
            estadoTexto = "Anunciando SonicLlave. Ya te puede ver el ESP32."
        }
    }

    func peripheralManager(
        _ peripheral: CBPeripheralManager,
        willRestoreState dict: [String: Any]
    ) {
        // iOS relanzo la app en segundo plano: retomar el anuncio.
        quiereAnunciar = true
        if peripheral.state == .poweredOn {
            empezarSiSePuede()
        }
    }
}
