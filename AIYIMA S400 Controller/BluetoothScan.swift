import Foundation
import CoreBluetooth
import Combine

final class BluetoothScan: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var status = "Scan for Bluetooth LE control services."
    @Published var devices: [CBPeripheral] = []
    @Published var services: [String] = []
    private var manager: CBCentralManager?
    private var selected: CBPeripheral?
    private var scanID = UUID()

    func scan() {
        if manager == nil {
            manager = CBCentralManager(delegate: self, queue: .main)
        } else {
            startScan()
        }
    }

    private func startScan() {
        guard let manager, manager.state == .poweredOn else {
            status = "Bluetooth is unavailable or permission is pending."
            return
        }
        devices = []
        services = []
        manager.scanForPeripherals(withServices: nil)
        status = "Scanning for 12 seconds…"
        let token = UUID()
        scanID = token
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, self.scanID == token else { return }
            self.manager?.stopScan()
            self.status = self.devices.isEmpty ? "No named S400 / BP10 LE advertisements found." : "Choose the speaker to inspect its GATT services."
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { startScan() }
        else { status = "Bluetooth state: \(central.state.rawValue). Check Bluetooth permission in System Settings." }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? "").lowercased()
        guard name.contains("s400") || name.contains("aiyima") || name.contains("bp10") else { return }
        if !devices.contains(where: { $0.identifier == peripheral.identifier }) {
            devices.append(peripheral)
        }
    }

    func inspect(_ peripheral: CBPeripheral) {
        if let selected { manager?.cancelPeripheralConnection(selected) }
        selected = peripheral
        services = []
        peripheral.delegate = self
        manager?.connect(peripheral)
        status = "Connecting to \(peripheral.name ?? "BLE device")…"
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
        status = "Discovering GATT services…"
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        status = error?.localizedDescription ?? "BLE connection failed."
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { status = error.localizedDescription; return }
        guard let list = peripheral.services else { return }
        for service in list { peripheral.discoverCharacteristics(nil, for: service) }
        status = "Found \(list.count) GATT services."
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error { services.append(error.localizedDescription); return }
        for char in service.characteristics ?? [] {
            var flags: [String] = []
            if char.properties.contains(.read) { flags.append("read") }
            if char.properties.contains(.write) { flags.append("write") }
            if char.properties.contains(.writeWithoutResponse) { flags.append("write without response") }
            if char.properties.contains(.notify) { flags.append("notify") }
            services.append("\(service.uuid.uuidString) / \(char.uuid.uuidString)  \(flags.joined(separator: ", "))")
        }
    }
}
