const { chromium } = require("playwright");
const assert = require("node:assert/strict");

async function check() {
    const browser = await chromium.launch();
    try {
        const page = await browser.newPage();
        const errors = [];
        page.on("pageerror", (error) => errors.push(error.message));
        page.setDefaultTimeout(6000);
        await page.goto("http://127.0.0.1:18080/");
        const logo = page.locator("header .brand img");
        await logo.evaluate((image) => image.decode());
        await page
            .context()
            .route("https://scalicon.com/**", (route) =>
                route.fulfill({ contentType: "text/html", body: "Scalicon" }),
            );
        const [site] = await Promise.all([
            page.waitForEvent("popup"),
            logo.click(),
        ]);
        await site.waitForLoadState();
        assert.equal(site.url(), "https://scalicon.com/");
        assert.equal(await site.evaluate(() => window.opener), null);
        await site.close();
        await page.waitForSelector("#robot2");
        const panelSizes = () =>
            page
                .locator("aside article")
                .evaluateAll((panels) =>
                    panels.map((panel) => panel.offsetHeight),
                );
        await page.waitForSelector("#source .directive");
        assert.equal(
            await page.innerText("#source-path"),
            "src/adapted_navigation_motion.erl",
        );
        assert.equal(
            await page
                .locator("#source code")
                .evaluate((el) => el.isContentEditable),
            false,
        );
        assert.equal(
            await page.locator('[role="tab"]').first().getAttribute("id"),
            "agents-tab",
        );
        assert(await page.isVisible("#agents"));
        const initial = await page.innerText("#agents");
        assert.match(initial, /WebSocket connected · \d+\.\d ms/);
        assert.match(initial, /Initial state received · \d+\.\d ms/);
        assert(
            await page.evaluate(() =>
                Array.from(document.querySelectorAll("#agents time")).every(
                    (el) =>
                        el.textContent === el.dateTime.slice(11, 23) &&
                        el.dateTime.endsWith("Z"),
                ),
            ),
        );
        assert.match(
            await page.textContent("#events"),
            /^\d\d:\d\d:\d\d\.\d{3}/,
        );
        assert(await page.isHidden("#policy"));
        await page.focus("#agents-tab");
        await page.keyboard.press("ArrowRight");
        assert(await page.isVisible("#policy"));
        assert(await page.isHidden("#journal"));
        assert((await page.locator("#source .line").count()) > 10);
        assert.equal(
            await page.textContent("#source code"),
            require("node:fs").readFileSync(
                "src/adapted_navigation_motion.erl",
                "utf8",
            ),
        );
        for (const [width, height] of [
            [1440, 900],
            [1280, 720],
            [1024, 650],
        ]) {
            await page.setViewportSize({ width, height });
            assert(
                await page.evaluate(
                    () =>
                        document.documentElement.scrollHeight <= innerHeight &&
                        document.documentElement.scrollWidth <= innerWidth,
                ),
            );
        }
        await page.setViewportSize({ width: 1280, height: 720 });
        await page.click("#events-tab");
        assert(await page.isVisible("#journal"));
        await page.keyboard.press("ArrowLeft");
        assert(await page.isVisible("#policy"));
        const initialSizes = await panelSizes();
        const summary = () => page.textContent("#fleet-stats");
        assert.match(await summary(), /Fleet +2 robots/);
        assert.match(await summary(), /Active policy +v1/);
        assert.match(
            await page.innerText("#policy"),
            /Token usage +Not applicable/,
        );
        assert.deepEqual(
            await page.evaluate(() =>
                usageLines({ input: 11, output: 22, requests: 3 }, "Live"),
            ),
            ["Tokens in / out  11 / 22", "API requests     3"],
        );
        assert(
            await page.evaluate(
                () =>
                    document.querySelector("#message").getBoundingClientRect()
                        .top ===
                    document
                        .querySelector("main section h2")
                        .getBoundingClientRect().top,
            ),
        );
        const start = await page.locator("#robot1").getAttribute("transform");
        const second = await page.locator("#robot2").getAttribute("transform");
        await page.click('[data-action="run"]');
        await page.waitForFunction(() =>
            document.querySelector("#tick").textContent.includes("Tick 1"),
        );
        await page.waitForFunction(
            ([first, second]) =>
                document.querySelector("#robot1").getAttribute("transform") !==
                    first &&
                document.querySelector("#robot2").getAttribute("transform") !==
                    second &&
                document
                    .querySelector("#policy")
                    .textContent.includes("Tick 1") &&
                /Moving +2/.test(
                    document.querySelector("#fleet-stats").textContent,
                ),
            [start, second],
        );
        await page.waitForFunction(
            () =>
                document.querySelector("#robot1").getAttribute("transform") ===
                "translate(150 210)",
        );
        assert(await page.isDisabled('[data-action="run"]'));
        await page.click('[data-action="reset"]');
        await page.waitForFunction(() => !world.running && world.tick === 0);
        assert.equal(await page.locator("#tool").count(), 0);
        assert.equal(
            (await page.locator("h1").innerText()).replace(/\s+/g, " "),
            "ERLANG AI COOKBOOK / ROBOTICS / ADAPTED NAVIGATION",
        );
        assert.equal(await page.locator("header #warning").count(), 1);
        assert(
            await page.evaluate(() =>
                ["idle", "drafting", "active", "failed"].every(
                    (phase) =>
                        sessionLabel({
                            mode: "live",
                            model: "test-model",
                            phase,
                        }) ===
                        "Live · test-model · Paid requests can start automatically.",
                ),
            ),
        );
        await page.evaluate(() => {
            const banner = document.querySelector("#warning");
            window.seenLabels = new Set([banner.textContent]);
            new MutationObserver(() =>
                window.seenLabels.add(banner.textContent),
            ).observe(banner, { childList: true });
        });
        assert.equal(await page.locator("#controls select").count(), 0);
        assert.equal(await page.locator("#controls [data-action]").count(), 2);
        assert.equal(await page.locator(".help").count(), 10);
        for (const id of [
            "agents-tab",
            "module-tab",
            "events-tab",
            "source-title",
        ]) {
            const icon = page.locator("#" + id + " + .help");
            const hint = page.locator("#hint-" + id);
            assert.equal(await icon.textContent(), "?");
            const offset = await icon.evaluate((help) => {
                const label = help.previousElementSibling;
                const range = document.createRange();
                range.selectNodeContents(label);
                const text = range.getBoundingClientRect();
                const circle = help.getBoundingClientRect();
                return Math.abs(
                    text.y + text.height / 2 - circle.y - circle.height / 2,
                );
            });
            assert(offset <= 1, id + " is not aligned with its hint");
            await page.hover("#" + id);
            assert(await hint.isHidden());
            await icon.hover();
            assert(await hint.isVisible());
            assert(
                await hint.evaluate(
                    (el) => el.getBoundingClientRect().right <= innerWidth,
                ),
            );
            await page.keyboard.press("Escape");
            assert(await hint.isHidden());
            await icon.focus();
            assert(await hint.isVisible());
            await page.keyboard.press("Escape");
        }
        assert(await page.isDisabled('[data-map="learn"]'));
        assert(await page.isDisabled('[data-map="fleet"]'));
        assert.equal(await page.locator("#demo + .help").count(), 1);
        assert(
            await page.evaluate(() => {
                const bounds = (selector) =>
                    document.querySelector(selector).getBoundingClientRect();
                const previous = bounds('[data-map="retreat"] + .help');
                const demo = bounds("#demo");
                const logo = bounds(".brand");
                return (
                    demo.left - previous.right < 16 &&
                    demo.left >= previous.right &&
                    demo.top === bounds('[data-map="learn"]').top &&
                    Math.abs(logo.top + logo.bottom - demo.top - demo.bottom) <
                        2
                );
            }),
        );
        const scale = page.locator('[data-map="fleet"]');
        await scale.hover({ force: true });
        assert(await page.isHidden("#hint-fleet"));
        await page.hover('[data-map="fleet"] + .help');
        assert((await page.innerText("#hint-fleet")).includes("activates v2"));
        await scale.hover({ force: true });
        assert(await page.isHidden("#hint-fleet"));
        await page.hover('[data-map="fleet"] + .help');
        await page.keyboard.press("Escape");
        assert(await page.isHidden("#hint-fleet"));
        await page.focus('[data-map="retreat"] + .help');
        assert(await page.isVisible("#hint-retreat"));
        const board = page.locator("svg");
        const cursor = () =>
            board.evaluate((map) => getComputedStyle(map).cursor);
        assert.notEqual(await cursor(), "crosshair");
        assert(await board.evaluate((map) => map.onclick === null));
        await board.click();
        assert.equal(await page.evaluate(() => world.map_revision), 0);
        const previousEpoch = await page.evaluate(() => world.epoch);
        assert.equal(
            await page.getAttribute("#source-panel", "data-state"),
            "baseline",
        );
        await page.click("#demo");
        await page.waitForFunction(
            (epoch) => world.epoch !== epoch && world.demo && !world.editable,
            previousEpoch,
        );
        await page.waitForFunction(() =>
            document
                .querySelector("#events")
                .textContent.includes("Conflict detected · Capability missing"),
        );
        assert.deepEqual(await panelSizes(), initialSizes);
        await page.waitForSelector(
            '#roles li:first-child[aria-current="step"]',
        );
        assert(await page.isDisabled('[data-action="reset"]'));
        assert.match(await summary(), /Blocked robots +2/);
        await page.evaluate(() => socket.close());
        await page.waitForFunction(
            () =>
                document.querySelector("#connection").textContent ===
                "Disconnected",
        );
        await page.waitForFunction(
            () =>
                document.querySelector("#connection").textContent ===
                "Connected",
        );
        assert((await page.locator("#policy").innerText()).includes("Tick 4"));
        assert.deepEqual(await panelSizes(), initialSizes);
        await page.waitForSelector('#source-panel[data-state="processing"]');
        page.setDefaultTimeout(60000);
        async function checkReplaySource() {
            await page.waitForFunction(
                () =>
                    world.policy.phase === "drafting" &&
                    document.querySelector("#source-title").textContent ===
                        "Incoming changes" &&
                    document.querySelector("#source").scrollTop > 0,
            );
            const samples = await page.evaluate(
                () =>
                    new Promise((resolve) => {
                        const panel = document.querySelector("#source");
                        const code = panel.querySelector("code");
                        const rows = [];
                        const observer = new MutationObserver(() => {
                            rows.push([
                                code.childElementCount,
                                panel.scrollHeight -
                                    panel.scrollTop -
                                    panel.clientHeight,
                            ]);
                            if (rows.length === 6) {
                                observer.disconnect();
                                resolve(rows);
                            }
                        });
                        observer.observe(code, { childList: true });
                        setTimeout(() => {
                            observer.disconnect();
                            resolve(rows);
                        }, 2000);
                    }),
            );
            assert.equal(samples.length, 6);
            samples.forEach(([lines, gap], i) => {
                assert.equal(lines, samples[0][0] + i);
                assert(Math.abs(gap) <= 1);
            });
        }
        await checkReplaySource();
        await page.waitForFunction(
            () =>
                document.querySelector("#source-title").textContent ===
                "Candidate source",
        );
        assert.match(await page.textContent("#source-path"), /Draft/);
        const outlines = page.locator("svg rect[stroke-dasharray]");
        await page.waitForFunction(
            () => world.scenario === "open_aisle" && world.frames.length > 0,
        );
        assert((await outlines.count()) > 0);
        await page.waitForFunction(
            () =>
                world.scenario === "open_aisle" &&
                world.leg === "complete" &&
                document.querySelector("#robot1").getAttribute("transform") ===
                    "translate(90 210)" &&
                document.querySelector("#robot2").getAttribute("transform") ===
                    "translate(570 210)",
        );
        assert.equal(await page.textContent("#robot1"), "01✓");
        assert.equal(await page.textContent("#robot2"), "02✓");
        assert.equal(await page.textContent("#message"), "Round trip complete");
        assert(await page.isDisabled("#demo"));
        await page.waitForFunction(
            () => world.scenario === "fleet" && world.tick === 0,
        );
        const fleetJobs = await page.evaluate(() => world.robots);
        assert.equal(fleetJobs.flatMap((r) => r.goals).length, 34);
        await page.waitForFunction(
            () => world.scenario === "fleet" && world.frames.length > 0,
        );
        assert.equal(await outlines.count(), 0);
        const directions = await page.evaluate(async () => {
            const symbols = new Set();
            const steps = {
                "0,1": "↓",
                "0,-1": "↑",
                "1,0": "→",
                "-1,0": "←",
                "0,0": "Ⅱ",
            };
            let previous = world;
            while (
                world.scenario === "fleet" &&
                world.tick < 18 &&
                symbols.size < 5
            ) {
                await new Promise((resolve) => setTimeout(resolve, 50));
                if (
                    world.tick === previous.tick + 1 &&
                    world.epoch === previous.epoch
                ) {
                    for (const robot of world.robots) {
                        if (!robot.goals.length) continue;
                        const start = previous.robots.find(
                            (r) => r.id === robot.id,
                        ).pos;
                        const delta = robot.pos.map(
                            (cell, i) => cell - start[i],
                        );
                        const symbol = document
                            .querySelector("#robot" + robot.id + " text")
                            .textContent.slice(-1);
                        if (symbol !== steps[delta.join(",")]) {
                            throw new Error(
                                "Wrong direction for R" +
                                    robot.id +
                                    " at tick " +
                                    world.tick,
                            );
                        }
                        symbols.add(symbol);
                    }
                }
                previous = world;
            }
            return [...symbols];
        });
        assert.deepEqual(directions.sort(), ["↑", "↓", "←", "→", "Ⅱ"].sort());
        await page.waitForFunction(
            () =>
                world.scenario === "fleet" &&
                world.robots.length === 20 &&
                world.robots.every((robot) => robot.task > 1),
        );
        await page.waitForFunction(
            () => world.scenario === "fleet" && world.resolved > 0,
        );
        assert(
            await page.evaluate(() => {
                const count = world.yielding.length;
                return (
                    world.moving +
                        count +
                        world.robots.filter(
                            (r) =>
                                !r.goals.length &&
                                r.pos.every(
                                    (cell, i) => cell === r.previous_pos[i],
                                ),
                        ).length ===
                        20 &&
                    document
                        .querySelector("#message")
                        .textContent.includes(count + " yielding") &&
                    Array.from(document.querySelectorAll("svg text")).filter(
                        (label) => label.textContent.endsWith("Ⅱ"),
                    ).length === count
                );
            }),
        );
        const stats = await summary();
        assert.match(await page.innerText("#policy"), /Active policy +v2/);
        assert.doesNotMatch(await page.innerText("#policy"), /Tokens in/);
        assert.match(stats, /Fleet +20 robots/);
        assert.match(stats, /Active policy +v2/);
        await page.click("#agents-tab");
        const feed = await page.textContent("#agents");
        assert.match(feed, /Implement missing resolve_conflict/);
        assert.match(feed, /Coder → Validator/);
        assert.match(feed, /194 lines · 7094 bytes/);
        assert.match(feed, /Compilation, safety and behavior checks passed/);
        assert.match(feed, /Approved · 6890B3F027A0/);
        assert.match(feed, /Hot-loaded v2 · \d+\.\d{3} ms/);
        assert.match(feed, /WebSocket reconnected/);
        const installedAt = await page.evaluate(() => {
            const [time] = world.policy.timeline.find(
                ([, action]) => action === "installed",
            );
            const stamp = new Date(time).toISOString();
            const row = [
                ...document.querySelectorAll("#agents .agent-row"),
            ].find((item) => item.textContent.includes("Hot-loaded v2"));
            return [stamp, row.querySelector("time").dateTime];
        });
        assert.equal(installedAt[0], installedAt[1]);
        console.log("Browser v2 installation UTC", installedAt[1]);
        assert.doesNotMatch(feed, /-module\(/);
        const fs = require("node:fs");
        const folder = "test/fixtures/replay/learn";
        const turns = JSON.parse(
            fs.readFileSync(folder + "/turns.json", "utf8"),
        );
        const tools = page.locator("#agents details");
        assert.equal(await tools.count(), turns.length);
        for (const [index, turn] of turns.entries()) {
            const block = turn.block;
            if (turn.attempt) {
                const path =
                    folder +
                    "/0" +
                    turn.attempt +
                    "/adapted_navigation_motion.erl.txt";
                block.input = { source: fs.readFileSync(path, "utf8") };
            }
            const tool = tools.nth(index);
            assert.equal(await tool.evaluate((el) => el.open), false);
            await tool.locator("summary").click();
            await tool.locator(".json-key").first().waitFor();
            assert.deepEqual(
                JSON.parse(await tool.locator("code").textContent()),
                block,
            );
            await tool.locator("summary").click();
        }
        assert.match(stats, /Conflicts resolved +[1-9]/);
        assert.match(stats, /Deliveries +[2-9][0-9]/);
        await page.click("#events-tab");
        const coordination = await page.innerText("#events");
        assert.match(coordination, /Traffic coordinated · R[0-9]+ \/ R/);
        assert.doesNotMatch(coordination, /Conflict \[|R1 \[|R2 \[/);
        assert.deepEqual(await panelSizes(), initialSizes);
        const red = () =>
            page.evaluate(() =>
                Array.from(
                    document.querySelectorAll(
                        'g[id^="robot"] rect[fill="var(--blocked)"]',
                    ),
                    (rect) => rect.parentNode.id,
                ).sort(),
            );
        assert.deepEqual(await red(), []);
        await page.waitForFunction(
            () => world.scenario === "fleet" && world.leg === "complete",
        );
        const demoFinish = await page.evaluate(() => world.tick);
        assert(demoFinish <= 56);
        async function checkFleetFinish() {
            await page.waitForTimeout(500);
            assert.deepEqual(
                await page.evaluate(() =>
                    world.robots.map((r) => [
                        r.id,
                        r.pos,
                        r.task,
                        r.goals,
                        document
                            .querySelector("#robot" + r.id)
                            .textContent.slice(-1),
                    ]),
                ),
                fleetJobs.map((r) => [
                    r.id,
                    r.goals.at(-1),
                    r.goals.length + 1,
                    [],
                    "✓",
                ]),
            );
            assert.equal(await page.evaluate(() => world.moving), 0);
            assert.equal(
                await page.textContent("#message"),
                "All deliveries complete",
            );
        }
        await checkFleetFinish();
        assert(await page.isDisabled("#demo"));
        for (const revision of [1, 2, 3, 11, 13]) {
            await page.waitForFunction(
                (n) =>
                    world.scenario === "retreat" &&
                    world.map_revision === n &&
                    !world.tick,
                revision,
            );
        }
        assert.equal(await outlines.count(), 0);
        const enclosed = () =>
            page.evaluate(() =>
                world.robots
                    .filter((robot) => robot.id === 18)
                    .map(({ pos: [x, y], task }) => [
                        x,
                        y,
                        task,
                        world.blocks.filter(
                            ([a, b]) =>
                                Math.max(Math.abs(x - a), Math.abs(y - b)) ===
                                1,
                        ).length,
                    ]),
            );
        const rings = [[12, 10, 1, 8]];
        const blocks = await page.evaluate(() => world.blocks.slice(0, 13));
        assert.deepEqual(blocks.slice(0, 2), [
            [15, 10],
            [9, 10],
        ]);
        assert.equal(new Set(blocks.map(String)).size, 13);
        for (const [x, y] of [...blocks.slice(0, 2), ...blocks.slice(-3)]) {
            assert.equal(
                blocks.filter(
                    ([a, b]) => Math.max(Math.abs(x - a), Math.abs(y - b)) <= 1,
                ).length,
                1,
            );
        }
        assert.deepEqual(await enclosed(), rings);
        const pair = () =>
            page.evaluate(() =>
                world.robots
                    .filter((r) => [7, 14].includes(r.id))
                    .map((r) => r.pos),
            );
        assert.deepEqual(await pair(), [
            [1, 1],
            [11, 1],
        ]);
        assert.equal(await page.evaluate(() => world.height), 14);
        await page.waitForFunction(() => world.waits >= 1);
        assert.deepEqual(await pair(), [
            [5, 1],
            [7, 1],
        ]);
        assert.deepEqual(await red(), ["robot14", "robot7"]);
        await page.waitForFunction(() => world.repair);
        const fleet = () =>
            page.evaluate(() =>
                world.robots
                    .filter((r) => ![7, 14].includes(r.id))
                    .map((r) => r.pos),
            );
        assert.deepEqual(await panelSizes(), initialSizes);
        assert.match(await summary(), /Blocked \/ obstacles +2 \/ 19/);
        assert.match(
            await summary(),
            /Repair status +detected|Repair status +drafting/,
        );
        assert.match(
            await page.innerText("#events"),
            /Unresolved conflict · Adaptation required/,
        );
        const background = await fleet();
        await page.waitForFunction(
            (tick) => world.tick > tick && world.repair,
            await page.evaluate(() => world.tick),
        );
        assert.deepEqual(await pair(), [
            [5, 1],
            [7, 1],
        ]);
        assert.deepEqual(await red(), ["robot14", "robot7"]);
        assert.notDeepEqual(await fleet(), background);
        await checkReplaySource();
        assert.notEqual(await cursor(), "crosshair");
        assert.equal(await page.locator("[data-map]:disabled").count(), 3);
        assert(await page.isDisabled("#demo"));
        assert(await page.isDisabled('[data-action="reset"]'));
        const identities = () =>
            page.evaluate(() => world.robots.map((robot) => robot.pid));
        const beforeRepair = await identities();
        await page.waitForFunction(
            () => world.policy.version === 3 && world.frames.length > 0,
        );
        assert((await outlines.count()) > 0);
        await page.waitForFunction(
            () => world.policy.version === 3 && !world.running,
        );
        assert(await page.isEnabled('[data-action="reset"]'));
        assert.deepEqual(await identities(), beforeRepair);
        assert.deepEqual(await enclosed(), rings);
        assert.equal(await page.textContent("#robot18"), "18✓");
        assert.equal(
            await page.getAttribute("#robot18 rect", "fill"),
            "var(--moving)",
        );
        assert.deepEqual(
            await page.evaluate(() =>
                world.robots
                    .filter((robot) => robot.enclosed)
                    .map((robot) => robot.id),
            ),
            [18],
        );
        assert.deepEqual(await red(), []);
        assert.equal(await page.innerText("#source-status"), "v3 installed");
        assert.match(await page.innerText("#source-path"), /BEAM hot-loaded/);
        assert((await page.locator("#source .function").count()) > 1);
        assert.match(await summary(), /Repair status +Installed/);
        assert.match(await summary(), /Active policy +v3/);
        assert(
            await page.evaluate(() =>
                world.robots.every((robot) => !robot.goals.length),
            ),
        );
        assert.notEqual(await cursor(), "crosshair");
        const result = await page.evaluate(() => ({
            requests: world.policy.requests,
            loads: world.policy.activation,
            pairs: world.robots
                .filter((robot) => [7, 14].includes(robot.id))
                .map((robot) => [robot.id, robot.pos, robot.goals]),
        }));
        assert.deepEqual(result, {
            requests: 0,
            loads: 2,
            pairs: [
                [7, [10, 1], []],
                [14, [2, 1], []],
            ],
        });
        console.log("Replay completed Learn, Scale and one Self-heal corridor");
        assert.deepEqual(await page.evaluate(() => [...window.seenLabels]), [
            "Replay · Local captures only",
        ]);
        await page.click('[data-map="fleet"]');
        await page.waitForFunction(() => world.scenario === "fleet");
        assert.equal(await page.evaluate(() => world.policy.version), 2);
        assert.notEqual(await cursor(), "crosshair");
        assert(await board.evaluate((map) => map.onclick === null));
        assert.deepEqual(
            await page.evaluate(() => world.robots.map((r) => r.goals)),
            fleetJobs.map((r) => r.goals),
        );
        await page.click('[data-action="run"]');
        await page.waitForFunction(
            () => world.leg === "complete" && !world.running,
        );
        await checkFleetFinish();
        await page.waitForTimeout(1200);
        assert.deepEqual(
            await page.evaluate(() => [
                world.scenario,
                world.tick,
                world.policy.requests,
            ]),
            ["fleet", demoFinish, 0],
        );
        assert(await page.isEnabled('[data-action="reset"]'));
        await page.click('[data-map="retreat"]');
        await page.waitForFunction(() => world.scenario === "retreat");
        assert.equal(await cursor(), "crosshair");
        const originalBlocks = await page.evaluate(() => world.blocks);
        const box = await board.boundingBox();
        const [goalX, goalY] = await page.evaluate(
            () => world.robots.find((r) => r.id === 1).goals[0],
        );
        const toggleStop = () =>
            board.click({
                position: {
                    x: (box.width * (goalX + 0.5)) / 21,
                    y: (box.height * (goalY + 0.5)) / 14,
                },
            });
        assert(await page.isVisible("#journal"));
        const journal = page.locator("#events");
        const atBottom = () =>
            journal.evaluate(
                (panel) =>
                    panel.scrollHeight - panel.clientHeight - panel.scrollTop <=
                    1,
            );
        for (let index = 0; index < 12; index++) {
            if (index === 9)
                await journal.evaluate((panel) => (panel.scrollTop = 0));
            if (index === 10) {
                await page.click("#module-tab");
                await page.click("#events-tab");
                assert.equal(
                    await journal.evaluate((panel) => panel.scrollTop),
                    0,
                );
            }
            if (index === 10)
                await journal.evaluate(
                    (panel) => (panel.scrollTop = panel.scrollHeight),
                );
            await toggleStop();
            await page.waitForFunction(
                (revision) => world.map_revision === revision,
                index + 1,
            );
            assert.equal(await atBottom(), index !== 9);
            assert(
                (await journal.textContent()).endsWith(
                    index % 2 ? "Obstacle removed" : "Obstacle added",
                ),
            );
        }
        await page.click('[data-action="run"]');
        await page.waitForFunction(() => world.tick === 1);
        assert(await board.evaluate((map) => map.onclick === null));
        await page.click('[data-action="reset"]');
        await page.waitForFunction(() => world.editable && !world.map_revision);
        await toggleStop();
        await page.waitForFunction(() => world.map_revision === 1);
        await page.click('[data-action="run"]');
        await page.waitForFunction(() => world.running);
        assert.notEqual(await cursor(), "crosshair");
        assert(await page.isDisabled('[data-map="learn"]'));
        assert(await page.isDisabled('[data-action="run"]'));
        assert(await board.evaluate((map) => map.onclick === null));
        await board.click();
        assert.equal(await page.evaluate(() => world.map_revision), 1);
        await page.click('[data-action="reset"]');
        await page.waitForFunction(() => world.map_revision === 0);
        assert.equal(await cursor(), "crosshair");
        assert.deepEqual(
            await page.evaluate(() => world.blocks),
            originalBlocks,
        );
        await toggleStop();
        await page.waitForFunction(() => world.map_revision === 1);
        await page.click('[data-action="run"]');
        await page.waitForFunction(
            () => world.leg === "complete" && !world.running,
        );
        assert(
            await page.evaluate(() =>
                world.robots.every((robot) => !robot.goals.length),
            ),
        );
        assert(
            await page.evaluate(
                () =>
                    world.robots.find((r) => r.id === 1).task > 1 &&
                    world.events.some(([, e]) =>
                        e.includes("R1 / skipped unreachable stop"),
                    ),
            ),
        );
        await page.click('[data-map="learn"]');
        await page.waitForFunction(() => world.scenario === "open_aisle");
        assert(await board.evaluate((map) => map.onclick === null));
        await page.reload();
        await page.waitForSelector("#robot2");
        await page.setViewportSize({ width: 390, height: 840 });
        assert(
            await page.evaluate(() => document.body.scrollWidth <= innerWidth),
        );
        assert.deepEqual(errors, []);
        console.log(
            "Browser Learn, obstacle toggling, reconnect and mobile checks passed",
        );
    } finally {
        await browser.close();
    }
}
check().catch((error) => {
    console.error(error);
    process.exitCode = 1;
});
