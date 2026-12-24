
# Audio Output

A [Raycast](https://raycast.com) extension to browse and switch between available macOS audio output devices.

## Features

- Lists available audio output devices.
- Shows the currently active physical output device.
- Switches the physical output through Proxy Audio Device.
- Preserves macOS software volume control.

## Requirements

- macOS
- [Raycast](https://raycast.com)
- [Proxy Audio Device](https://github.com/briankendall/proxy-audio-device), installed and selected as the default macOS audio output.

## How It Works

The extension includes a universal Swift helper that communicates with Proxy Audio Device to change its physical output destination.

Proxy Audio Device must remain the default macOS output device. This allows macOS software volume controls to continue working, including with monitors that do not expose hardware volume control.

The helper binary is bundled with the extension, so neither Swift nor Xcode Command Line Tools are required at runtime.

## Development

    npm install
    npm run dev

## Build

    npm run build

## Validation

    npm run lint

## License

MIT
