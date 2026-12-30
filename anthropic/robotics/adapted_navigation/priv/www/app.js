"use strict";
const find = (selector) => document.querySelector(selector);
const board = find("svg");
let socket,
    world,
    animation,
    lastUpdate = 0;
const phases = {
    detected: ["Coordinator", "Checking conflict"],
    drafting: ["Coder", "Writing code"],
    validating: ["Validator", "Testing code"],
    reviewing: ["Reviewer", "Checking code"],
    activating: ["Controller", "Loading code"],
};
const helpText = {
    learn: "Two robots learn to pass each other and return to their starting points.",
    fleet: "20 robots use the learned passing rules to complete 34 deliveries and park.",
    retreat:
        "Only Self-heal allows obstacles. Before Run, click a free cell to add one or click it again to remove it. The pair uses a side pocket to pass.",
    demo: "Run all three scenarios. Self-heal places three random obstacles, surrounds R18 and adds one barrier on each side.",
    run: "Start the selected scenario. Starting locks the map.",
    "agents-tab":
        "Follow agent decisions. Select a tool name to see its JSON response.",
    "module-tab": "Check the active Erlang version, validation and API usage.",
    "events-tab": "Track robot movement, conflicts and server checks in UTC.",
    "source-title":
        "Read the installed Erlang code or inspect a draft before activation.",
    reset: "Restart this scenario and clear any obstacles you added.",
};

function addHelp(button) {
    const action = button.dataset.map || button.dataset.action || button.id;
    const panelHelp = button.closest("article");
    const group = document.createElement("span");
    group.className = "action-group";
    const help = document.createElement("button");
    help.className = "help";
    help.textContent = "?";
    help.setAttribute("aria-label", "About " + button.textContent.trim());
    const tip = document.createElement("span");
    tip.id = "hint-" + action;
    tip.className = "hint";
    tip.setAttribute("role", "tooltip");
    tip.hidden = true;
    tip.textContent = helpText[action];
    help.setAttribute("aria-describedby", tip.id);
    button.setAttribute("aria-describedby", tip.id);
    button.before(group);
    group.append(button, help, tip);

    if (panelHelp) {
        group.classList.add("panel-help");
        document.body.append(tip);
    }
    function show() {
        document
            .querySelectorAll(".hint")
            .forEach((item) => (item.hidden = true));
        tip.hidden = false;
        const bounds = (panelHelp ? help : group).getBoundingClientRect();
        const left = Math.min(bounds.left, innerWidth - tip.offsetWidth - 12);
        if (panelHelp) {
            const top = bounds.bottom + 6;
            tip.style.position = "fixed";
            tip.style.top =
                (top + tip.offsetHeight <= innerHeight
                    ? top
                    : bounds.top - tip.offsetHeight - 6) + "px";
            tip.style.left = Math.max(12, left) + "px";
        } else tip.style.left = Math.max(12, left) - bounds.left + "px";
    }
    help.onmouseenter = show;
    help.onmouseleave = () => (tip.hidden = true);
    help.onfocus = show;
    help.onclick = show;
    help.onblur = () => (tip.hidden = true);
}

document
    .querySelectorAll("[data-map], [data-action], [role=tab], #source-title")
    .forEach(addHelp);

document.addEventListener("keydown", (event) => {
    if (event.key === "Escape")
        document
            .querySelectorAll(".hint")
            .forEach((tip) => (tip.hidden = true));
});
setInterval(() => {
    if (
        lastUpdate &&
        performance.now() - lastUpdate > 6500 &&
        socket.readyState === 1
    )
        socket.close();
}, 1000);
function sessionLabel(policy) {
    if (policy.technical)
        return "Replay · Technical test of Claude source · No Reviewer approval";
    if (policy.mode === "live")
        return (
            "Live · " +
            policy.model +
            " · Paid requests can start automatically."
        );
    if (policy.mode === "replay") return "Replay · Local captures only";
    return "Offline · Local execution";
}

function usageLines(policy, mode) {
    const lines = [];
    if (mode === "Live") {
        lines.push("Tokens in / out  " + policy.input + " / " + policy.output);
    } else if (mode === "Replay") {
        lines.push("Token usage      Not applicable");
    } else {
        lines.push("Active policy    v" + policy.version);
    }
    lines.push(
        "API requests     " + (mode === "Offline" ? 0 : policy.requests),
    );
    if (mode === "Offline" && policy.mode === "live" && policy.requests) {
        lines.push(
            "Live session     " + policy.requests + " requests",
            "Live tokens      " + policy.input + " / " + policy.output,
        );
    }
    return lines;
}

function incident(robot, data) {
    if (data.scenario === "open_aisle")
        return data.policy.version === 1 && robot.blocked;
    return (
        data.scenario === "retreat" &&
        [7, 14].includes(robot.id) &&
        (data.repair || (robot.blocked && !data.frames.length))
    );
}

function updateStats(data) {
    const { robots, policy } = data;
    const held = robots.filter((robot) => incident(robot, data));
    const deliveries = robots.reduce(
        (total, robot) => total + robot.task - 1,
        0,
    );
    const rows = [["Fleet", robots.length + " robots"]];
    if (data.scenario === "open_aisle") {
        rows.push(
            ["Moving", data.moving],
            ["Blocked robots", held.length],
            [
                "Trip",
                {
                    outbound: "Outbound",
                    returning: "Returning",
                    complete: "Complete",
                }[data.leg],
            ],
            ["Tick", data.tick],
        );
    } else if (data.scenario === "fleet") {
        rows.push(
            ["Moving", data.moving],
            ["Yielding", data.yielding.length],
            ["Deliveries", deliveries],
            ["Conflicts resolved", data.resolved],
        );
    } else {
        const yielding = data.yielding.filter(
            (id) => !held.some((robot) => robot.id === id),
        ).length;
        const repair =
            policy.failure ||
            ["failed", "rejected", "expired", "unavailable"].includes(
                policy.phase,
            )
                ? "Stopped"
                : data.repair
                  ? policy.phase
                  : policy.version >= 3
                    ? "Installed"
                    : data.waits > 15
                      ? "No route"
                      : held.length
                        ? "Checking"
                        : "Idle";
        rows.push(
            ["Moving / yielding", data.moving + " / " + yielding],
            ["Blocked / obstacles", held.length + " / " + data.blocks.length],
            ["Deliveries / resolved", deliveries + " / " + data.resolved],
            ["Repair status", repair],
        );
    }
    rows.push(["Active policy", "v" + policy.version]);
    const summary = rows
        .map(([name, value]) => name.padEnd(22) + value)
        .join("\n");
    const panel = find("#fleet-stats");
    if (panel.textContent !== summary) panel.textContent = summary;
}

function connect() {
    lastUpdate = performance.now();
    const started = lastUpdate;
    let opened;
    socket = new WebSocket(
        (location.protocol === "https:" ? "wss://" : "ws://") +
            location.host +
            "/ws",
    );
    socket.onopen = () => {
        opened = performance.now();
    };
    socket.onclose = () => {
        find("#connection").textContent = "Disconnected";
        find("#message").textContent = "Reconnecting…";
        setTimeout(connect, 1200);
    };
    socket.onmessage = (event) => {
        lastUpdate = performance.now();
        const data = JSON.parse(event.data);
        if (data.type === "heartbeat") return;
        if (data.type === "source") {
            installed = data.source;
            sourceInfo(world.policy);
            return;
        }
        if (data.result) {
            find("#notice").textContent =
                data.result === "accepted"
                    ? ""
                    : "Command rejected · " + data.result;
            return;
        }
        if (data.type !== "world.snapshot") return;
        if (data.connected_at) {
            connectionRows = [
                [
                    data.connected_at,
                    world ? "WebSocket reconnected" : "WebSocket connected",
                    opened - started,
                ],
                [
                    data.snapshot_at,
                    "Initial state received",
                    lastUpdate - started,
                ],
            ];
        }
        const old = world;
        data.policy.tool_calls ??= old?.policy.tool_calls ?? [];
        world = data;
        board.onclick = data.editable ? toggleObstacle : null;
        board.classList.toggle("editable", data.editable);
        const policy = data.policy;
        const busy = policy.gate !== "closed" && policy.phase !== "activating";
        const [agent, reason] = phases[policy.phase] || [
            "Controller",
            "Processing the incident",
        ];
        const session = { live: "Live", replay: "Replay", offline: "Offline" }[
            policy.mode
        ];
        const mode = !busy && data.capability ? "Offline" : session;
        find("#warning").textContent = sessionLabel(policy);
        const current =
            data.scenario === "open_aisle"
                ? "learn"
                : data.scenario === "fleet"
                  ? "fleet"
                  : "retreat";
        const demoLocked =
            data.demo && (data.running || policy.gate !== "closed");
        const demoHint =
            "Demo in progress. Controls unlock when it finishes or stops.";
        find('[data-action="reset"]').disabled = demoLocked;
        find("#hint-reset").textContent = demoLocked
            ? demoHint
            : helpText.reset;
        const lock = demoLocked
            ? demoHint
            : policy.gate !== "closed"
              ? "Wait for the code update to finish."
              : data.running
                ? "Wait for completion or use Reset scenario to switch."
                : "";
        document.querySelectorAll("[data-map], #demo").forEach((button) => {
            const action = button.dataset.map || "demo";
            const selected = current === action;
            const needsLearn =
                (action === "fleet" || action === "retreat") &&
                !data.capability;
            const reason = demoLocked
                ? demoHint
                : selected
                  ? "Already selected. Use Reset scenario to restart."
                  : needsLearn
                    ? "Locked until Learn activates v2. Press Run in Learn and wait for the code update."
                    : lock;
            button.disabled = Boolean(reason);
            button.classList.toggle("active", selected);
            const tip = find("#hint-" + action);
            const text = [reason, helpText[action]].filter(Boolean).join(" ");
            if (tip.textContent !== text) tip.textContent = text;
        });
        sourceInfo(policy);
        updateAgents(policy, data.scenario, data.started_at);
        const activeRole =
            busy &&
            {
                detected: 0,
                drafting: 1,
                reviewing: 2,
            }[data.policy.phase];
        document
            .querySelectorAll("#roles li")
            .forEach((role, index) =>
                role.setAttribute(
                    "aria-current",
                    index === activeRole ? "step" : "false",
                ),
            );
        const conflict = data.robots.some((robot) => robot.blocked);
        find("#connection").textContent = "Connected";
        const descriptions = {
            occupied_cell: "Path enters an occupied cell",
            recursion: "Unsafe recursion",
            alternate_lane: "Obstacle pass failed",
            bilateral_pass: "Open pass failed",
            beam_contract: "Invalid exports",
            compile_or_warning: "Compilation failed",
        };
        const blocked = data.robots.filter((robot) => robot.blocked).length;
        const motion =
            data.scenario === "fleet" && data.running && data.tick
                ? data.moving +
                  " moving · " +
                  data.yielding.length +
                  " yielding"
                : data.repair && data.running
                  ? "Pair held · Fleet moving"
                  : busy
                    ? "Waiting"
                    : data.frames.length
                      ? "Reserved"
                      : conflict
                        ? blocked === data.robots.length
                            ? "Blocked"
                            : blocked + " waiting"
                        : data.running
                          ? "Moving"
                          : data.tick === 0
                            ? "Ready"
                            : "Stopped";
        let status = motion;
        if (busy)
            status = agent + " · " + reason + " · " + policy.elapsed + "s";
        else if (policy.phase === "unavailable")
            status = data.repair
                ? "Pair stopped · v3 unavailable"
                : "Replay unavailable";
        else if (policy.failure?.startsWith("Reviewer:"))
            status = "Reviewer stopped · See events";
        else if (policy.failure) status = "Stopped · See events";
        else if (["failed", "expired", "rejected"].includes(policy.phase))
            status = descriptions[policy.validation] || "Workflow stopped";
        else if (data.leg === "complete")
            status =
                data.scenario === "open_aisle"
                    ? "Round trip complete"
                    : data.robots.some((robot) => robot.enclosed)
                      ? "Reachable deliveries complete"
                      : "All deliveries complete";
        else if (data.leg === "finishing" && data.running)
            status = "Finishing deliveries";
        else if (!data.running)
            status = data.tick ? "Stopped" : "Ready · Press Run";
        else if (data.robots.some((robot) => robot.unreachable))
            status = "Goal unreachable";
        else if (data.scenario === "retreat" && data.demo && !data.tick)
            status = "Placing obstacles · " + data.map_revision + "/13";
        else if (data.scenario === "retreat" && data.waits)
            status =
                data.waits > 15
                    ? "No safe route · Reset scenario"
                    : "R7 + R14 · Checking route " + data.waits + "/15";
        else if (data.scenario !== "open_aisle")
            status =
                (data.scenario === "fleet" ? "Scale" : "Self-heal") +
                " · " +
                motion;
        else if (data.frames.length)
            status = "Passing · " + data.frames.length + " steps left";
        else if (conflict) status = "Waiting for a safe path";
        else
            status = data.leg === "returning" ? "Returning" : "Moving to goals";
        find("#message").textContent = status;
        find('[data-action="run"]').disabled =
            data.running || policy.gate !== "closed" || data.leg === "complete";
        find("#hint-run").textContent =
            lock ||
            (data.leg === "complete"
                ? "Use Reset scenario to run again."
                : helpText.run);
        find("#tick").textContent =
            (data.demo ? "Demo" : "Interactive") + "  /  Tick " + data.tick;
        updateStats(data);
        const lines = data.events.slice().reverse();
        for (const [time, action, detail] of (policy.timeline || [])
            .slice()
            .reverse()) {
            if (time < data.started_at) continue;
            if (action === "tool") {
                lines.push([time, "Tool · " + policy.tool_calls[detail].name]);
                continue;
            }
            const result =
                action === "validation"
                    ? " · " + detail
                    : action === "installed"
                      ? " · v" + detail.version
                      : "";
            lines.push([time, "Workflow · " + action + result]);
        }
        const journal = lines
            .sort((a, b) => a[0] - b[0])
            .map(([time, text]) => utcTime(time) + "  " + text);
        updateJournal(journal.join("\n"), old?.epoch !== data.epoch);
        find("#policy").textContent = [
            "Tick " +
                data.tick +
                " · " +
                motion +
                " · " +
                (busy ? agent + " " + policy.elapsed + "s" : mode),
            "Version          v" +
                data.policy.version +
                " · " +
                policy.digest.slice(0, 10),
            "Execution mode   " + mode,
            "Code origin      " +
                (policy.technical
                    ? "Test only · no review"
                    : data.capability
                      ? "Claude via Live"
                      : "Baseline"),
            "Validation       " +
                (policy.validation ||
                    (data.capability ? "Installed" : "Pending")),
            "Workflow         " + data.policy.phase,
            "Hot loads        " + policy.activation,
            ...(data.policy.failure
                ? ["Failure          " + data.policy.failure]
                : []),
            "Attempts         " + data.policy.attempts,
            ...usageLines(policy, mode),
            "forward/1   backward/1",
            "resolve_conflict/3   " + (data.capability ? "present" : "missing"),
        ].join("\n");
        if (
            !old ||
            old.epoch !== data.epoch ||
            old.tick !== data.tick ||
            old.map_revision !== data.map_revision ||
            old.repair !== data.repair ||
            old.policy.version !== policy.version ||
            JSON.stringify([old.robots, old.frames, old.stalled]) !==
                JSON.stringify([data.robots, data.frames, data.stalled])
        )
            paint(old);
    };
}
function send(type, extra = {}) {
    if (!world || socket.readyState !== 1) return;
    socket.send(
        JSON.stringify({
            type,
            request_id:
                crypto.randomUUID?.() ||
                String(Date.now()) + "-" + Math.random(),
            epoch: world.epoch,
            map_revision: world.map_revision,
            ...extra,
        }),
    );
}
function robotLabel(robot, paused, unresolved) {
    if (paused) return "Ⅱ";
    if (unresolved) return "×";
    if (!robot.goals.length) return "✓";
    const [x, y] = robot.pos;
    const [beforeX, beforeY] = robot.previous_pos ?? robot.pos;
    if (y !== beforeY) return y > beforeY ? "↓" : "↑";
    if (x !== beforeX) return x > beforeX ? "→" : "←";
    return "Ⅱ";
}

function paint(old) {
    cancelAnimationFrame(animation);
    const { width, height, walls, blocks, robots } = world;
    board.style.setProperty("--ratio", width / height);
    board.setAttribute("viewBox", "0 0 " + width * 60 + " " + height * 60);
    let content = `<defs><pattern id="grid" width="60" height="60" patternUnits="userSpaceOnUse"><rect width="60" height="60" fill="none" stroke="var(--grid)" stroke-width="2"/></pattern>
        <pattern id="stripe" width="10" height="10" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><rect width="5" height="10" fill="#666"/></pattern></defs>
        <rect width="100%" height="100%" fill="url(#grid)"/>`;
    for (const [x, y] of walls)
        content += `<g transform="translate(${x * 60 + 5} ${y * 60 + 5})"><rect width="50" height="50" rx="5" fill="#dedfdd" stroke="#c8c9c7" stroke-width="3"/><path d="M10 8v34 M40 8v34" stroke="#babbb9" stroke-width="5"/></g>`;
    for (const [x, y] of blocks)
        content += `<rect x="${x * 60 + 3}" y="${y * 60 + 3}" width="54" height="54" fill="url(#stripe)"/>`;
    if (
        world.demo &&
        world.scenario === "retreat" &&
        !world.tick &&
        world.map_revision
    ) {
        const [x, y] = blocks[0];
        content += `<rect x="${x * 60 + 3}" y="${y * 60 + 3}" width="54" height="54" fill="none" stroke="var(--accent)" stroke-width="6"/>`;
    }
    const visibleFrames = world.scenario === "fleet" ? [] : world.frames;
    for (const frame of visibleFrames) {
        for (const [x, y] of Object.values(frame)) {
            content += `<rect x="${x * 60 + 6}" y="${y * 60 + 6}" width="48" height="48" fill="none" stroke="#b34d00" stroke-dasharray="6 4" stroke-width="3"/>`;
        }
    }
    for (const robot of robots) {
        const paused =
            world.stalled.includes(robot.id) ||
            (robot.enclosed && !robot.at_station);
        const unresolved = incident(robot, world);
        const label = robotLabel(robot, paused, unresolved);
        content += `<g id="robot${robot.id}"><rect x="-24" y="-20" width="48" height="40" rx="9" fill="${paused ? "var(--muted)" : unresolved ? "var(--blocked)" : "var(--moving)"}" stroke="#242424" stroke-width="3"/><text text-anchor="middle" y="6" fill="white" font-weight="bold">${String(robot.id).padStart(2, "0")}${label}</text></g>`;
    }
    board.innerHTML = content;
    const start = performance.now();
    const animate =
        old &&
        old.epoch === world.epoch &&
        old.tick + 1 === world.tick &&
        !matchMedia("(prefers-reduced-motion: reduce)").matches;
    function draw(now) {
        const fraction = animate
            ? Math.max(0, Math.min(1, (now - start) / 320))
            : 1;
        for (const robot of robots) {
            const previous = robot.previous_pos ?? robot.pos;
            const xy = robot.pos.map(
                (cell, index) =>
                    30 +
                    60 *
                        (previous[index] + fraction * (cell - previous[index])),
            );
            find("#robot" + robot.id).setAttribute(
                "transform",
                "translate(" + xy.join(" ") + ")",
            );
        }
        if (fraction < 1) animation = requestAnimationFrame(draw);
    }
    draw(start);
}
function toggleObstacle(event) {
    if (!world) return;
    const local = new DOMPoint(event.clientX, event.clientY).matrixTransform(
        board.getScreenCTM().inverse(),
    );
    send("toggle", {
        cell: [Math.floor(local.x / 60), Math.floor(local.y / 60)],
    });
}
document
    .querySelectorAll("[data-action]")
    .forEach((button) => (button.onclick = () => send(button.dataset.action)));
document.querySelectorAll("[data-map]").forEach((button) => {
    button.onclick = () => send("scenario", { scenario: button.dataset.map });
});
connect();
