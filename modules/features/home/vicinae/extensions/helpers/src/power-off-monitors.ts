import { closeMainWindow, getPreferenceValues, showToast, Toast } from "@vicinae/api";
import { runCommandString } from "./utils/run-command";

interface Preferences {
  command: string;
}

export default async function Command() {
  const { command } = getPreferenceValues<Preferences>();
  try {
    await runCommandString(command);
    await closeMainWindow();
  } catch (error) {
    await showToast({
      style: Toast.Style.Failure,
      title: "Failed to power off monitors",
      message: error instanceof Error ? error.message : String(error),
    });
  }
}
