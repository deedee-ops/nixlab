import { Action, ActionPanel, List, closeMainWindow, getPreferenceValues, showToast, Toast } from "@vicinae/api";
import { execFile } from "node:child_process";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

interface Preferences {
  devices: string;
}

interface Args {
  url: string;
}

interface Device {
  name: string;
  id: string;
}

function parseDevices(raw: string): Device[] {
  return raw
    .split(",")
    .map((s) => s.trim())
    .filter(Boolean)
    .map((entry) => {
      const colon = entry.indexOf(":");
      if (colon === -1) return { name: entry, id: entry };
      return { name: entry.slice(0, colon).trim(), id: entry.slice(colon + 1).trim() };
    });
}

export default function Command(props: { arguments: Args }) {
  const { devices: rawDevices } = getPreferenceValues<Preferences>();
  const { url } = props.arguments;
  const devices = parseDevices(rawDevices);

  async function castTo(device: Device) {
    try {
      await execFileAsync("ytcast", ["-d", device.id, url]);
      await closeMainWindow();
    } catch (error) {
      await showToast({ style: Toast.Style.Failure, title: "ytcast failed", message: String(error) });
    }
  }

  return (
    <List searchBarPlaceholder="Select a device...">
      {devices.map((device) => (
        <List.Item
          key={device.id}
          title={device.name}
          subtitle={device.id !== device.name ? device.id : undefined}
          actions={
            <ActionPanel>
              <Action title="Cast" onAction={() => castTo(device)} />
            </ActionPanel>
          }
        />
      ))}
    </List>
  );
}
