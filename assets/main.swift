import Foundation
import CoreAudio
import Darwin

private struct AudioDeviceInfo {
    let id: AudioDeviceID
    let name: String
    let uid: String
}

private let systemObject = AudioObjectID(kAudioObjectSystemObject)
private let proxyBoxUID = "ProxyAudioBox_UID"
private let proxyDeviceUID = "ProxyAudioDevice_UID"
private let outputDeviceConfig: Int32 = 1

private func fail(_ message: String) -> Never {
    fputs("audio-output: \(message)\n", stderr)
    exit(EXIT_FAILURE)
}

private func check(_ status: OSStatus, _ operation: String) {
    guard status == noErr else {
        fail("\(operation) falló (Core Audio: \(status)).")
    }
}

private func address(
    _ selector: AudioObjectPropertySelector,
    scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: scope,
        mElement: kAudioObjectPropertyElementMain
    )
}

private func stringProperty(
    _ object: AudioObjectID,
    _ selector: AudioObjectPropertySelector
) -> String? {
    var property = address(selector)
    var result: CFString?
    var size = UInt32(MemoryLayout<CFString?>.size)

    let status = withUnsafeMutablePointer(to: &result) {
        AudioObjectGetPropertyData(
            object, &property, 0, nil, &size, $0
        )
    }

    guard status == noErr, let result else {
        return nil
    }

    return result as String
}

private func proxyBox() -> AudioObjectID {
    var property = address(kAudioHardwarePropertyTranslateUIDToBox)
    var uid = proxyBoxUID as CFString
    var boxID = AudioObjectID(kAudioObjectUnknown)
    var size = UInt32(MemoryLayout<AudioObjectID>.size)

    let status = withUnsafePointer(to: &uid) {
        AudioObjectGetPropertyData(
            systemObject,
            &property,
            UInt32(MemoryLayout<CFString>.size),
            $0,
            &size,
            &boxID
        )
    }

    guard status == noErr, boxID != kAudioObjectUnknown else {
        fail("No se encontró Proxy Audio Device. ¿Está instalado y activo?")
    }

    return boxID
}

private func setBoxIdentify(_ value: Int32, on box: AudioObjectID) {
    var property = address(kAudioObjectPropertyIdentify)
    var identify = value

    check(
        AudioObjectSetPropertyData(
            box,
            &property,
            0,
            nil,
            UInt32(MemoryLayout<Int32>.size),
            &identify
        ),
        "configurar Proxy Audio Device"
    )
}

private func configureProxy() -> AudioObjectID {
    let box = proxyBox()
    let pid = getpid()

    guard pid > 1 else {
        fail("PID inválido para registrar el configurador.")
    }

    setBoxIdentify(Int32(pid), on: box)
    return box
}

private func proxyOutputUID() -> String {
    let box = configureProxy()

    // Solicita al driver el valor actual de ConfigType::outputDevice.
    setBoxIdentify(-outputDeviceConfig, on: box)

    guard let uid = stringProperty(box, kAudioObjectPropertyName),
          !uid.isEmpty else {
        fail("No se pudo consultar el destino de Proxy Audio Device.")
    }

    return uid
}

private func setProxyOutputDevice(_ uid: String) {
    let box = configureProxy()
    let config = "outputDevice=\(uid)" as CFString
    var property = address(kAudioObjectPropertyName)
    var value = config

    check(
        withUnsafePointer(to: &value) {
            AudioObjectSetPropertyData(
                box,
                &property,
                0,
                nil,
                UInt32(MemoryLayout<CFString>.size),
                $0
            )
        },
        "cambiar destino de Proxy Audio Device"
    )
}

private func devices() -> [AudioDeviceInfo] {
    var property = address(kAudioHardwarePropertyDevices)
    var size: UInt32 = 0

    check(
        AudioObjectGetPropertyDataSize(
            systemObject, &property, 0, nil, &size
        ),
        "enumerar dispositivos"
    )

    let count = Int(size) / MemoryLayout<AudioDeviceID>.size
    guard count > 0 else { return [] }

    var ids = [AudioDeviceID](repeating: 0, count: count)

    check(
        ids.withUnsafeMutableBufferPointer {
            AudioObjectGetPropertyData(
                systemObject,
                &property,
                0,
                nil,
                &size,
                $0.baseAddress!
            )
        },
        "leer dispositivos"
    )

    return ids.compactMap { id in
        var outputProperty = address(
            kAudioDevicePropertyStreamConfiguration,
            scope: kAudioDevicePropertyScopeOutput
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
            id,
            &outputProperty,
            0,
            nil,
            &outputSize,
            buffer
        ) == noErr else {
            return nil
        }

        let audioBuffers = UnsafeMutableAudioBufferListPointer(
            buffer.assumingMemoryBound(to: AudioBufferList.self)
        )

        guard audioBuffers.contains(where: { $0.mNumberChannels > 0 }),
              let name = stringProperty(id, kAudioObjectPropertyName),
              let uid = stringProperty(id, kAudioDevicePropertyDeviceUID),
              uid != proxyDeviceUID else {
            return nil
        }

        return AudioDeviceInfo(id: id, name: name, uid: uid)
    }
}

private func printDevices() {
    let currentUID = proxyOutputUID()

    for device in devices() {
        let marker = device.uid == currentUID ? "* " : "  "
        print("\(marker)\(device.name)\n    \(device.uid)")
    }
}

private func run() {
    let args = Array(CommandLine.arguments.dropFirst())

    guard let command = args.first else {
        fail("uso: native-audio list | status | set device <UID>")
    }

    switch command {
    case "list":
        printDevices()

    case "status":
        let uid = proxyOutputUID()
        let name = devices().first(where: { $0.uid == uid })?.name ?? uid
        print(name)

    case "set":
        guard args.count == 3,
              args[1] == "device" || args[1] == "output-device" else {
            fail("uso: native-audio set device <UID>")
        }

        let uid = args[2]

        guard let device = devices().first(where: { $0.uid == uid }) else {
            fail("UID de salida desconocido. Ejecuta 'native-audio list'.")
        }

        setProxyOutputDevice(uid)
        print("Salida cambiada a: \(device.name)")

    case "help", "--help", "-h":
        print("""
        Uso:

          native-audio list
          native-audio status
          native-audio set device <UID>
        """)

    default:
        fail("comando desconocido: \(command)")
    }
}

run()