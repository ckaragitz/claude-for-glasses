/** Run the fake Claude API on its own (used by the iOS ClaudeKit tests). Prints its URL. */
import { startFakeAnthropic } from "./fake-anthropic.ts";

const fake = await startFakeAnthropic();
console.log(fake.url);
process.stdin.resume();
process.stdin.on("end", () => void fake.close().then(() => process.exit(0)));
