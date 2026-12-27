import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var llave: LlaveBluetooth

    var body: some View {
        VStack(spacing: 24) {
            Spacer()

            Image(systemName: llave.anunciando ? "key.fill" : "key")
                .font(.system(size: 72))
                .foregroundColor(llave.anunciando ? .green : .gray)

            Text("Sonic Llave")
                .font(.largeTitle)
                .fontWeight(.bold)

            Text(llave.estadoTexto)
                .font(.body)
                .multilineTextAlignment(.center)
                .padding(.horizontal)

            if llave.anunciando {
                Button("Detener") { llave.detener() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            } else {
                Button("Iniciar") { llave.iniciar() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(!llave.bluetoothListo)
            }

            Spacer()

            Text("Deja el Bluetooth encendido. Puedes minimizar la app; "
                 + "en segundo plano iOS anuncia menos seguido, asi que "
                 + "lo probamos en mesa antes de confiar en el carro.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
                .padding(.bottom)
        }
        .padding()
    }
}
