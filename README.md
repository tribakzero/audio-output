# Audio Output

Raycast extension to switch macOS audio output devices using Proxy Audio.

## Requirements

- macOS
- Raycast
- Node.js
- Xcode Command Line Tools
- Proxy Audio Device driver installed and loaded

## Features

- Lists available audio output devices.
- Marks the currently selected device.
- Switches output devices with Enter.
- Copies device UIDs.
- Refreshes the list with Cmd + R.

## Development

Install dependencies:

    npm install

Start the extension:

    npm run dev

Build:

    npm run build

## CLI

The extension bundles its own copy of:

- main.swift
- proxy-audio.sh

At runtime, these files are copied to Raycast's support directory.
The Swift binary is compiled there when needed.