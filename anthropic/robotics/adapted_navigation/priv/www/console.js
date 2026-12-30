"use strict";

const tabs = [...document.querySelectorAll('[role="tab"]')];
const eventLog = document.querySelector("#events");
let followLog = true;
let savedTop = 0;

function selectTab(selected) {
    if (eventLog.clientHeight) {
        savedTop = eventLog.scrollTop;
        followLog =
            eventLog.scrollHeight - eventLog.clientHeight - savedTop <= 4;
    }
    for (const tab of tabs) {
        const active = tab === selected;
        tab.tabIndex = active ? 0 : -1;
        tab.setAttribute("aria-selected", String(active));
        document.getElementById(tab.getAttribute("aria-controls")).hidden =
            !active;
    }
    if (eventLog.clientHeight)
        eventLog.scrollTop = followLog ? eventLog.scrollHeight : savedTop;
    if (agentLog.clientHeight)
        agentLog.scrollTop = agentFollow ? agentLog.scrollHeight : agentTop;
    selected.focus();
}
for (const tab of tabs) {
    tab.onclick = () => selectTab(tab);
    tab.onkeydown = (event) => {
        if (["ArrowRight", "ArrowLeft", "Home", "End"].includes(event.key)) {
            event.preventDefault();
            if (event.key === "Home") selectTab(tabs[0]);
            else if (event.key === "End") selectTab(tabs.at(-1));
            else {
                const step = event.key === "ArrowLeft" ? -1 : 1;
                selectTab(
                    tabs[
                        (tabs.indexOf(tab) + step + tabs.length) % tabs.length
                    ],
                );
            }
        }
    };
}

function updateJournal(text, reset) {
    if (reset) followLog = true;
    if (eventLog.textContent === text) return;
    if (!reset && eventLog.clientHeight)
        followLog =
            eventLog.scrollHeight -
                eventLog.clientHeight -
                eventLog.scrollTop <=
            4;
    eventLog.textContent = text;
    if (followLog) eventLog.scrollTop = eventLog.scrollHeight;
}

// Only text nodes contain provider content. Generated line numbers stay out of copied source.
const tokens =
    /(?<comment>%.*)|(?<string>"(?:\\.|[^"\\])*"?|'(?:\\.|[^'\\])*'?)|(?<directive>^-[a-z_]+|\b(?:case|end|of|when|if|andalso|orelse|not|fun)\b)|(?<variable>\b[A-Z_][\w@]*)|(?<number>\b\d+)|(?<function>\b[a-z][\w@]*(?=\s*[(\/]))|(?<atom>\b[a-z][\w@]*)/g;
function highlightLine(text) {
    const line = document.createElement("span");
    line.className = "line";
    let offset = 0;
    for (const match of text.matchAll(tokens)) {
        line.append(text.slice(offset, match.index));
        const token = document.createElement("span");
        token.className = Object.keys(match.groups).find(
            (key) => match.groups[key] !== undefined,
        );
        token.textContent = match[0];
        line.append(token);
        offset = match.index + match[0].length;
    }
    line.append(text.slice(offset));
    return line;
}

const sourceView = document.querySelector("#source");
const code = sourceView.querySelector("code");
let installed = "";
let displayed = "";
let previewing = false;
let replayTimer;

function renderSource(text, draft, replay) {
    clearTimeout(replayTimer);
    if (displayed === text && draft === previewing) return;
    if (replay) {
        if (!previewing || !text.startsWith(displayed)) {
            code.replaceChildren();
            sourceView.scrollLeft = 0;
            displayed = "";
            previewing = true;
        }
        const start = displayed.length + (code.childElementCount ? 1 : 0);
        const end = text.indexOf("\n", start);
        const next = end < 0 ? text.length : end;
        if (code.childElementCount) code.append("\n");
        code.append(highlightLine(text.slice(start, next)));
        displayed = text.slice(0, next);
        sourceView.scrollTop = sourceView.scrollHeight;
        if (next < text.length)
            replayTimer = setTimeout(() => renderSource(text, true, true), 20);
        return;
    }
    const follow =
        !previewing ||
        sourceView.scrollHeight -
            sourceView.clientHeight -
            sourceView.scrollTop <=
            4;
    const previousTop = sourceView.scrollTop;
    const lines = text.split("\n");
    const fragment = document.createDocumentFragment();
    lines.forEach((line, index) => {
        if (index) fragment.append("\n");
        fragment.append(highlightLine(line));
    });
    code.replaceChildren(fragment);
    sourceView.scrollTop = draft
        ? follow
            ? sourceView.scrollHeight
            : previousTop
        : 0;
    if (previewing !== draft || !draft) sourceView.scrollLeft = 0;
    displayed = text;
    previewing = draft;
}

function sourceInfo(policy) {
    const processing = policy.gate !== "closed" && policy.phase !== "detected";
    const failed = ["failed", "rejected", "expired", "unavailable"].includes(
        policy.phase,
    );
    const version = "v" + policy.version;
    const baseline = policy.version === 1;
    const draft = processing && !!policy.preview;
    const stage = {
        drafting: policy.mode === "live" ? "Generating" : "Replay",
        validating: "Validating",
        reviewing: "Reviewing",
        activating: "Loading",
    };
    const panel = document.querySelector("#source-panel");
    panel.dataset.state = failed
        ? "failed"
        : processing
          ? "processing"
          : baseline
            ? "baseline"
            : "installed";
    const editing = draft && policy.phase === "drafting";
    document.querySelector("#source-title").textContent = editing
        ? "Incoming changes"
        : draft
          ? "Candidate source"
          : "Active source";
    document.querySelector("#source-status").textContent = failed
        ? "Stopped · " + version + " active"
        : processing
          ? (stage[policy.phase] || "Processing") + " · " + policy.elapsed + "s"
          : version + (baseline ? " baseline" : " installed");
    const file = "adapted_navigation_motion.erl";
    document.querySelector("#source-path").textContent = draft
        ? file + " · Draft · " + version + " active"
        : baseline
          ? "src/" + file
          : file +
            (policy.technical
                ? " · Technical test"
                : " · Claude · BEAM hot-loaded");
    renderSource(
        draft ? policy.preview : installed,
        draft,
        editing && policy.mode === "replay",
    );
}

const agentLog = document.querySelector("#agents");
let agentTop = 0;
let agentFollow = true;
let lastFeed = "";
agentLog.onscroll = () => {
    if (!agentLog.clientHeight) return;
    agentTop = agentLog.scrollTop;
    agentFollow = agentLog.scrollHeight - agentLog.clientHeight - agentTop <= 5;
};

let connectionRows = [];
function utcTime(time) {
    return new Date(time).toISOString().slice(11, 23);
}

// Render the admitted fields as text. Long source strings stay inside the disclosure.
function toolDetails(tool) {
    const details = document.createElement("details");
    const summary = document.createElement("summary");
    summary.textContent = tool.name;
    const json = document.createElement("code");
    details.append(summary, json);
    details.ontoggle = () => {
        if (!details.open) {
            json.replaceChildren();
            return;
        }
        agentFollow = false;
        const text = JSON.stringify(tool, null, 4);
        let offset = 0;
        for (const match of text.matchAll(/"(?:\\.|[^"\\])*"/g)) {
            json.append(text.slice(offset, match.index));
            const token = document.createElement("span");
            offset = match.index + match[0].length;
            token.className = text[offset] === ":" ? "json-key" : "json-value";
            token.textContent = match[0];
            json.append(token);
        }
        json.append(text.slice(offset));
        agentLog.scrollTop +=
            summary.getBoundingClientRect().top -
            agentLog.getBoundingClientRect().top -
            6;
    };
    return details;
}

function updateAgents(policy, scenario, startedAt) {
    const entries = policy.timeline || [];
    const live = policy.mode === "live";
    const lines =
        policy.phase === "drafting" && policy.preview
            ? policy.preview.trimEnd().split("\n").length
            : 0;
    const key = JSON.stringify([
        entries,
        connectionRows,
        startedAt,
        lines,
        policy.phase,
        policy.version,
        scenario,
        policy.elapsed,
        policy.failure,
    ]);
    if (key === lastFeed) return;
    lastFeed = key;
    const feed = [];
    const previous = new Map(
        [...agentLog.querySelectorAll("[data-call]")].map((item) => [
            item.dataset.call,
            item,
        ]),
    );
    if (!entries.length) agentFollow = true;
    function row(time, role, message, active = false, target = "", tone = "") {
        const item = document.createElement("div");
        item.className = "agent-row " + tone;
        const label = document.createElement("b");
        label.className = role.toLowerCase();
        if (active) label.classList.add("working");
        label.textContent = target ? role + " → " + target : role;
        const clock = document.createElement("time");
        clock.dateTime = new Date(time).toISOString();
        clock.textContent = utcTime(time);
        const body = document.createElement("div");
        body.textContent = message;
        item.append(clock, label, body);
        feed.push([time, item]);
        return item;
    }
    for (const [time, label, duration] of connectionRows) {
        row(time, "System", label + " · " + duration.toFixed(1) + " ms");
    }
    if (!entries.length) {
        row(
            startedAt,
            "System",
            "v" +
                policy.version +
                " active · " +
                (live
                    ? "Live"
                    : policy.mode === "replay"
                      ? "Replay · Recorded tool calls"
                      : "Offline"),
        );
    }
    let attempt = 0;
    const history = [...entries].reverse();
    for (const [index, [time, action, detail]] of history.entries()) {
        const active =
            policy.gate !== "closed" &&
            action === entries[0][1] &&
            time === entries[0][0];
        const elapsed = " · " + policy.elapsed + "s";
        switch (action) {
            case "detected":
                attempt = 0;
                row(
                    time,
                    "Coordinator",
                    "Robots need help passing each other" +
                        (active ? elapsed : ""),
                    active,
                );
                break;
            case "drafting":
                attempt++;
                if (active)
                    row(
                        time,
                        "Coder",
                        (live ? "Generating" : "Reading recorded code") +
                            " · Attempt " +
                            attempt +
                            (lines ? " · " + lines + " lines" : "") +
                            elapsed,
                        true,
                    );
                break;
            case "validating":
                if (active)
                    row(
                        time,
                        "Validator",
                        "Testing navigation" + elapsed,
                        true,
                    );
                break;
            case "reviewing":
                if (active)
                    row(
                        time,
                        "Reviewer",
                        "Reviewing candidate" + elapsed,
                        true,
                    );
                break;
            case "tool": {
                const tool = policy.tool_calls[detail];
                const next = history[index + 1];
                const approved =
                    next?.[1] === "approved" &&
                    next[2] === tool.input.candidate_id;
                const key = [time, detail, tool.id, approved].join("/");
                if (previous.has(key)) {
                    feed.push([time, previous.get(key)]);
                    break;
                }
                const input = tool.input;
                let item;
                switch (tool.name) {
                    case "request_implementation":
                        item = row(
                            time,
                            "Coordinator",
                            input.message,
                            false,
                            "Coder",
                        );
                        break;
                    case "submit_candidate": {
                        const size = new TextEncoder().encode(
                            input.source,
                        ).length;
                        const count = input.source
                            .replace(/\n$/, "")
                            .split("\n").length;
                        item = row(
                            time,
                            "Coder",
                            "Changes · Attempt " +
                                attempt +
                                " · " +
                                count +
                                " lines · " +
                                size +
                                " bytes",
                            false,
                            "Validator",
                        );
                        break;
                    }
                    case "approve_candidate":
                        item = row(
                            time,
                            "Reviewer",
                            (approved
                                ? "✓ Approved · "
                                : "Approval returned · ") +
                                input.candidate_id.slice(0, 12),
                            false,
                            "Coordinator",
                            approved ? "success" : "",
                        );
                        break;
                    case "request_changes":
                        item = row(
                            time,
                            "Reviewer",
                            input.message,
                            false,
                            "Coder",
                            "failure",
                        );
                        break;
                    default:
                        item = row(
                            time,
                            "Coordinator",
                            input.message,
                            false,
                            "Operator",
                            "failure",
                        );
                }
                item.dataset.call = key;
                item.append(toolDetails(tool));
                break;
            }
            case "validation":
                if (detail === "passed")
                    row(
                        time,
                        "Validator",
                        "✓ Compilation, safety and behavior checks passed",
                        false,
                        "Reviewer",
                        "success",
                    );
                else
                    row(
                        time,
                        "Validator",
                        detail === "forbidden_syntax_or_call"
                            ? "Rejected · Unsupported Erlang syntax or call"
                            : detail === "alternate_lane"
                              ? "Rejected · Could not pass the obstacle"
                              : "Rejected · " + detail,
                        false,
                        "",
                        "failure",
                    );
                break;
            case "submitted":
            case "changes":
            case "approved":
                break;
            case "unavailable":
                row(time, "System", "No verified Replay capture");
                break;
            case "installed":
                row(
                    time,
                    "System",
                    "✓ Hot-loaded v" +
                        detail.version +
                        " · " +
                        (detail.load_us / 1000).toFixed(3) +
                        " ms",
                    false,
                    "",
                    "success",
                );
                break;
            default:
                row(
                    time,
                    "System",
                    "Workflow " + action + (detail ? " · " + detail : ""),
                    false,
                    "",
                    "failure",
                );
        }
    }
    if (scenario === "fleet")
        row(
            startedAt,
            "System",
            "Scale · Sharing v" + policy.version + " across the fleet",
        );
    else if (!entries.length)
        row(startedAt, "Coordinator", "Waiting for a conflict");
    const ordered = feed.sort((a, b) => a[0] - b[0]).map(([, item]) => item);
    for (const item of [...agentLog.children])
        if (!ordered.includes(item)) item.remove();
    ordered.forEach((item, index) => {
        if (agentLog.children[index] !== item)
            agentLog.insertBefore(item, agentLog.children[index] || null);
    });
    if (agentLog.clientHeight)
        agentLog.scrollTop = agentFollow ? agentLog.scrollHeight : agentTop;
}
