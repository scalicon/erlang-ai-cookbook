const fs = require("node:fs");
const assert = require("node:assert/strict");
const { chromium } = require("playwright");

async function validateDocumentation() {
    const browser = await chromium.launch();
    try {
        const page = await browser.newPage();
        await page.addScriptTag({
            path: process.env.NODE_PATH + "/mermaid/dist/mermaid.min.js",
        });
        const readme = fs.readFileSync("README.md", "utf8");
        let count = 0;
        for (const file of ["architecture", "operations", "scenarios"]) {
            const path = "docs/" + file + ".md";
            const contents = fs.readFileSync(path, "utf8");
            assert(readme.includes(path));
            assert(!/!\[|<img\b/i.test(contents));
            for (const match of contents.matchAll(
                /```mermaid\n([\s\S]+?)```/g,
            )) {
                await page.evaluate(async (diagram) => {
                    await window.mermaid.parse(diagram);
                }, match[1]);
                count++;
            }
        }
        assert(count >= 5);
        console.log(count + " Mermaid diagrams parsed");
    } finally {
        await browser.close();
    }
}
validateDocumentation().catch((error) => {
    console.error(error);
    process.exitCode = 1;
});
