const { chromium } = require("playwright"); const fs = require("fs");
(async () => { const b = await chromium.launch(), p = await b.newPage({ viewport: { width: 1024, height: 768 } });
  for (const f of fs.readdirSync("quick/photos").filter((f) => f.endsWith(".html"))) { await p.goto(`file://${process.cwd()}/quick/photos/${f}`); await p.screenshot({ path: `quick/photos/${f.replace("html", "jpg")}`, type: "jpeg", quality: 80 }); fs.unlinkSync(`quick/photos/${f}`); }
  await b.close(); })();
