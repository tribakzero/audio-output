import Foundation
import CoreAudio
import AudioToolbox

private let boxUID = "ProxyAudioBox_UID"
private let proxyDeviceUID = "ProxyAudioDevice_UID"

private enum Config: Int32, CaseIterable {
    case outputDevice = 1
    case bufferFrameSize = 2
    case deviceName = 3
    case activeCondition = 4
    case hideWhenUnavailable = 5

    var key: String {
        switch self {
        case .outputDevice: return "outputDevice"
        case .bufferFrameSize: return "outputDeviceBufferFrameSize"
        case .deviceName: return "deviceName"
        case .activeCondition: return "outputDeviceActiveCondition"
        case .hideWhenUnavailable: return "outputDeviceHideWhenUnavailable"
        }
    }
}

private struct AudioDeviceInfo {
    let id: AudioDeviceID
    let name: String
    let uid: String
}

private func fail(_ message: String) -> Never {
    fputs("proxy-audio: \(message)\n", stderr)
    exit(EXIT_FAILURE)
}

private func check(_ status: OSStatus, _ operation: String) {
    guard status == noErr else {
        fail("\(operation) falló (Core Audio: \(status)).")
    }
}

private func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
}

private func boxID() -> AudioObjectID {
    let uid = boxUID as CFString
    var box = AudioObjectID(kAudioObjectUnknown)
    var property = address(kAudioHardwarePropertyTranslateUIDToBox)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)
    let status = withUnsafePointer(to: uid) { uidPointer in
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &property,
            UInt32(MemoryLayout<CFString>.size), uidPointer,
            &size, &box
        )
    }
    check(status, "buscar Proxy Audio Device")
    guard box != kAudioObjectUnknown else {
        fail("No encuentro Proxy Audio Device. ¿Está instalado y cargado el driver?")
    }
    return box
}

private func setIdentify(_ box: AudioObjectID, _ value: Int32) {
    var property = address(kAudioObjectPropertyIdentify)
    var value = value
    check(AudioObjectSetPropertyData(
        box, &property, 0, nil,
        UInt32(MemoryLayout<Int32>.size), &value
    ), "inicializar comunicación con el driver")
}

private func readBoxName(_ box: AudioObjectID) -> String {
    var property = address(kAudioObjectPropertyName)
    var result: CFString?
    var size = UInt32(MemoryLayout<CFString?>.size)
    check(withUnsafeMutablePointer(to: &result) {
        AudioObjectGetPropertyData(box, &property, 0, nil, &size, $0)
    }, "leer configuración")
    guard let result else { fail("El driver devolvió un valor vacío.") }
    return result as String
}

private func writeBoxName(_ box: AudioObjectID, _ string: String) {
    var property = address(kAudioObjectPropertyName)
    var value: CFString? = string as CFString
    check(withUnsafePointer(to: &value) {
        AudioObjectSetPropertyData(
            box, &property, 0, nil,
            UInt32(MemoryLayout<CFString?>.size), $0
        )
    }, "escribir configuración")
}

private func get(_ box: AudioObjectID, _ config: Config) -> String {
    // The original settings app registers its PID once, then selects the
    // configuration field by writing the negative ConfigType to Identify.
    setIdentify(box, -config.rawValue)
    return readBoxName(box)
}

private func set(_ box: AudioObjectID, _ config: Config, _ value: String) {
    // The driver's SetBoxPropertyData parses "key=value" for the registered PID.
    writeBoxName(box, "\(config.key)=\(value)")
}

private func stringProperty(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var property = address(selector)
    var result: CFString?
    var size = UInt32(MemoryLayout<CFString?>.size)
    let status = withUnsafeMutablePointer(to: &result) {
        AudioObjectGetPropertyData(object, &property, 0, nil, &size, $0)
    }
    guard status == noErr, let result else { return nil }
    return result as String
}

private func defaultOutputDeviceUID() -> String? {
    var property = address(kAudioHardwarePropertyDefaultOutputDevice)
    var deviceID = AudioDeviceID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)

    let status = AudioObjectGetPropertyData(
        AudioObjectID(kAudioObjectSystemObject),
        &property,
        0,
        nil,
        &size,
        &deviceID
    )

    fputs("DEBUG status: \(status), deviceID: \(deviceID), size: \(size)\n", stderr)

    guard status == noErr, deviceID != kAudioObjectUnknown else {
        return nil
    }

    return stringProperty(deviceID, kAudioDevicePropertyDeviceUID)
}

private func devices() -> [AudioDeviceInfo] {
    var property = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0

    check(AudioObjectGetPropertyDataSize(
        AudioObjectID(kAudioObjectSystemObject), &property, 0, nil, &size
    ), "enumerar dispositivos")

    let count = Int(size) / MemoryLayout<AudioDeviceID>.size
    var ids = [AudioDeviceID](repeating: 0, count: count)

    check(ids.withUnsafeMutableBufferPointer {
        AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &property, 0, nil, &size, $0.baseAddress!
        )
    }, "leer dispositivos")

    return ids.compactMap { id in
        var outputProperty = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )

        var outputSize: UInt32 = 0

        guard AudioObjectGetPropertyDataSize(
            id, &outputProperty, 0, nil, &outputSize
        ) == noErr, outputSize > 0 else {
            return nil
        }

        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(outputSize),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { buffer.deallocate() }

        guard AudioObjectGetPropertyData(
            id, &outputProperty, 0, nil, &outputSize, buffer
        ) == noErr else {
            return nil
        }

        let audioBuffers = UnsafeMutableAudioBufferListPointer(
            buffer.assumingMemoryBound(to: AudioBufferList.self)
        )

        let hasOutput = audioBuffers.contains { $0.mNumberChannels > 0 }

        guard hasOutput,
              let name = stringProperty(id, kAudioObjectPropertyName),
              let uid = stringProperty(id, kAudioDevicePropertyDeviceUID),
              uid != proxyDeviceUID else {
            return nil
        }

        return AudioDeviceInfo(id: id, name: name, uid: uid)
    }
}

private func printUsage() {
    print("""
    Uso:
      proxy-audio list
      proxy-audio status
      proxy-audio get <output-device|device-name|buffer|active-condition|hide-when-unavailable>
      proxy-audio set output-device <UID>
      proxy-audio set device-name <nombre>
      proxy-audio set buffer <4...2048>
      proxy-audio set active-condition <0|1|2>
      proxy-audio set hide-when-unavailable <true|false>

    active-condition: 0 = dispositivo virtual activo; 1 = usuario activo; 2 = siempre.
    """)
}

private func run() {
    let args = Array(CommandLine.arguments.dropFirst())
    guard let command = args.first else { printUsage(); return }

    if command == "list" {
        let list = devices()
        let currentBox = boxID()

        setIdentify(currentBox, Int32(getpid()))

        let currentUID = get(currentBox, .outputDevice)

        for device in list {
            let marker = device.uid == currentUID ? "* " : "  "
            print("\(marker)\(device.name)\n    \(device.uid)")
        }
        return
    }

    let box = boxID()
    // Register this process as the driver's configurator before using the
    // Identify/Name property channel, exactly as the settings app does.
    setIdentify(box, Int32(getpid()))
    switch command {
    case "status":
        let values = [
            ("Nombre virtual", get(box, .deviceName)),
            ("Salida (UID)", get(box, .outputDevice)),
            ("Buffer", get(box, .bufferFrameSize) + " frames"),
            ("Condición activa", get(box, .activeCondition)),
            ("Ocultar si no disponible", get(box, .hideWhenUnavailable))
        ]
        for (label, value) in values { print("\(label): \(value)") }

        let uid = get(box, .outputDevice)
        if let device = devices().first(where: { $0.uid == uid }) {
            print("Salida física: \(device.name)")
        } else {
            print("Salida física: no disponible")
        }

    case "get":
        guard args.count == 2, let config = config(named: args[1]) else {
            fail("indica un parámetro válido. Ejecuta 'proxy-audio help'.")
        }
        print(get(box, config))

    case "set":
        guard args.count >= 3, let config = config(named: args[1]) else {
            fail("uso: proxy-audio set <parámetro> <valor>")
        }
        let value = args.dropFirst(2).joined(separator: " ")
        validate(config, value)
        set(box, config, value)

        let updatedValue = get(box, config)

        switch config {
        case .outputDevice:
            let name = devices().first(where: { $0.uid == updatedValue })?.name ?? updatedValue
            print("Salida cambiada a: \(name)")
        case .bufferFrameSize:
            print("Buffer cambiado a: \(updatedValue) frames")
        case .deviceName:
            print("Nombre virtual cambiado a: \(updatedValue)")
        case .activeCondition:
            print("Condición activa cambiada a: \(updatedValue)")
        case .hideWhenUnavailable:
            print("Ocultar si no disponible: \(updatedValue)")
        }
    case "help", "--help", "-h":
        printUsage()
    default:
        printUsage()
        fail("comando desconocido: \(command)")
    }
}

private func config(named name: String) -> Config? {
    switch name {
    case "output-device": return .outputDevice
    case "device-name": return .deviceName
    case "buffer": return .bufferFrameSize
    case "active-condition": return .activeCondition
    case "hide-when-unavailable": return .hideWhenUnavailable
    default: return nil
    }
}

private func validate(_ config: Config, _ value: String) {
    switch config {
    case .outputDevice:
        guard devices().contains(where: { $0.uid == value }) else {
            fail("UID de salida desconocido. Ejecuta 'proxy-audio list'.")
        }
    case .deviceName:
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            fail("el nombre no puede estar vacío.")
        }
        guard !value.contains("\n"), !value.contains("\r") else {
            fail("el nombre no puede contener saltos de línea.")
        }
    case .bufferFrameSize:
        guard let n = UInt32(value), (4...2048).contains(n) else {
            fail("el buffer debe ser un entero entre 4 y 2048.")
        }
    case .activeCondition:
        guard ["0", "1", "2"].contains(value) else {
            fail("active-condition debe ser 0, 1 o 2.")
        }
    case .hideWhenUnavailable:
        guard ["true", "false", "1", "0"].contains(value.lowercased()) else {
            fail("usa true/false.")
        }
    }
}

run()
