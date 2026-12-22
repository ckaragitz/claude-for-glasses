import { realpathSync } from "node:fs";
import { pathToFileURL } from "node:url";

/** Whether this file is the one being run, also from a folder with a space in its name or through a link. */
export function isMain(url: string): boolean {
  try { return !!process.argv[1] && url === pathToFileURL(realpathSync(process.argv[1])).href; } catch { return false; }
}
