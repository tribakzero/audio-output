import {
  Action,
  ActionPanel,
  Icon,
  List,
  showHUD,
  showToast,
  Toast,
  environment,
  Color,
} from "@raycast/api";

import { useCallback, useEffect, useState } from "react";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import { copyFile, mkdir } from "node:fs/promises";
import path from "node:path";

const execFileAsync = promisify(execFile);

type AudioDevice = {
  name: string;
  uid: string;
  isCurrent: boolean;
};

const bundledCLI = environment.assetsPath;
const supportCLI = path.join(environment.supportPath, "proxy-audio");

async function prepareCLI(): Promise<string> {
  await mkdir(supportCLI, { recursive: true });

  await copyFile(
    path.join(bundledCLI, "main.swift"),
    path.join(supportCLI, "main.swift")
  );

  await copyFile(
    path.join(bundledCLI, "proxy-audio.sh"),
    path.join(supportCLI, "proxy-audio.sh")
  );

  return path.join(supportCLI, "proxy-audio.sh");
}

async function runCLI(args: string[]): Promise<string> {
  const script = await prepareCLI();

  const { stdout } = await execFileAsync("/bin/bash", [script, ...args], {
    encoding: "utf8",
    maxBuffer: 1024 * 1024,
  });

  return stdout.trim();
}

function parseDevices(output: string): AudioDevice[] {
  const lines = output.split(/\r?\n/);
  const devices: AudioDevice[] = [];

  for (let i = 0; i < lines.length; i++) {
    const rawName = lines[i].trim();
    const isCurrent = rawName.startsWith("*");
    const name = rawName.replace(/^\*\s*/, "");

    if (!name || !lines[i + 1]) {
      continue;
    }

    const uid = lines[i + 1].trim();

    if (!uid) {
      continue;
    }

    devices.push({
      name,
      uid,
      isCurrent,
    });

    i++;
  }

  return devices;
}

export default function Command() {
  const [devices, setDevices] = useState<AudioDevice[]>([]);
  const [isLoading, setIsLoading] = useState(true);
  const [error, setError] = useState<string | undefined>();

  const refresh = useCallback(async () => {
    setIsLoading(true);
    setError(undefined);

    try {
      const output = await runCLI(["list"]);
      setDevices(parseDevices(output));
    } catch (err) {
      const message =
        err instanceof Error ? err.message : String(err);

      setError(message);

      await showToast({
        style: Toast.Style.Failure,
        title: "No se pudieron cargar los dispositivos",
        message,
      });
    } finally {
      setIsLoading(false);
    }
  }, []);

  useEffect(() => {
    void refresh();
  }, [refresh]);

  const selectDevice = useCallback(
    async (device: AudioDevice) => {
      if (device.isCurrent) {
        await showHUD(`${device.name} ya está seleccionada`);
        return;
      }

      try {
        await runCLI(["set", "device", device.uid]);

        await showHUD(`Salida cambiada a ${device.name}`);

        await refresh();
      } catch (err) {
        const message =
          err instanceof Error ? err.message : String(err);

        await showToast({
          style: Toast.Style.Failure,
          title: "No se pudo cambiar la salida",
          message,
        });
      }
    },
    [refresh]
  );

  return (
    <List
      isLoading={isLoading}
      selectedItemId={devices.find((device) => device.isCurrent)?.uid}
      searchBarPlaceholder="Buscar dispositivo de audio..."
    >
      {error ? (
        <List.EmptyView
          icon={Icon.ExclamationMark}
          title="Error al consultar Proxy Audio"
          description={error}
        />
      ) : devices.length === 0 && !isLoading ? (
        <List.EmptyView
          icon={Icon.Speaker}
          title="No hay dispositivos disponibles"
          description="No se encontraron salidas de audio."
        />
      ) : (
        devices.map((device) => (
          <List.Item
            id={device.uid}
            key={device.uid}
            title={device.name}
            subtitle={device.uid}
            icon={
              device.isCurrent
                ? { source: Icon.Speaker, tintColor: Color.Green }
                : Icon.Speaker
            }
            accessories={
              device.isCurrent
                ? [{ tag: { value: "En uso", color: Color.Green } }]
                : []
            }
            actions={
              <ActionPanel>
                <Action
                  title={
                    device.isCurrent
                      ? "Dispositivo actual"
                      : "Usar dispositivo"
                  }
                  icon={Icon.CheckCircle}
                  onAction={() => selectDevice(device)}
                />

                <Action.CopyToClipboard
                  title="Copiar UID"
                  content={device.uid}
                />

                <Action
                  title="Actualizar dispositivos"
                  icon={Icon.ArrowClockwise}
                  shortcut={{ modifiers: ["cmd"], key: "r" }}
                  onAction={refresh}
                />
              </ActionPanel>
            }
          />
        ))
      )}
    </List>
  );
}