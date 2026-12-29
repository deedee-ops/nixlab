import { execFile } from "node:child_process";
import { promisify } from "node:util";

const execFileAsync = promisify(execFile);

// Splits "cmd arg1 arg2" on whitespace and runs via execFile (no shell).
export async function runCommandString(command: string): Promise<void> {
  const [bin, ...args] = command.trim().split(/\s+/).filter(Boolean);
  await execFileAsync(bin, args);
}
