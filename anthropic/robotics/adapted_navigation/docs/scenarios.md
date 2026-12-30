# Warehouse scenarios

## Controls

For a guided tour, click **Run Demo**. It starts over at Learn, discards manual edits and locks the controls until the demo finishes or fails. You can still switch tabs and open the **?** hints. Hover over a question mark or focus it with the keyboard. Escape closes the hint.

To explore at your own pace, click **Run**. After Learn installs v2, you can choose Scale or Self-heal. Wait for the current run to finish or use **Reset scenario** to return to setup. Reset clears your obstacles. In Live, running Learn again can incur new charges.

Only **Self-heal** lets you edit the map. Before pressing **Run**, click a free cell to add a barrier. Click it again to remove it. You cannot change walls, built-in obstacles or occupied cells. Starting the run locks the map.

The header shows how you launched the session. **Offline** in **Active Module** means the robots are using local code. A Live session can still make paid requests when a later incident needs help.

### Learn

Watch robots 01 and 02 on the 11 × 7 map. They start at (1, 3) and (9, 3). At tick 4 they both want (5, 3). They stop at (4, 3) and (6, 3) because v1 has no `resolve_conflict/3`.

Follow the handoff in [Agent Console](#inspecting-the-running-module). Once v2 loads, either robot can yield. Both must pass safely, reach their destinations and return home. The demo holds the two check marks for 1.5 seconds before switching maps.

### Scale

Watch **Deliveries** in **Server Events**. The 20 robots share the same v2 code and work through 34 deliveries. Each parks at its final destination. Both **Run** and **Run Demo** use a 375 ms tick and stop after 160 ticks if work remains. On success the demo shows the finished fleet for 1.5 seconds.

An arrow shows the last confirmed move, Ⅱ means waiting and ✓ means the robot has finished. Waiting for traffic is normal. Scale hides the dashed paths so you can see the whole fleet. The controller still reserves cells and checks each move.

**Moving** and **Yielding** describe the last tick. A robot with a job counts as yielding if it stayed put without a manual stop. Overlapping conflicts count as one encounter. **Traffic coordinated** appears once everyone involved has moved and no competing moves or reservations remain.

### Self-heal

Follow robots 07 and 14 in the upper corridor. They start at (1, 1) and (11, 1) and head for (10, 1) and (2, 1). When they meet at (5, 1) and (7, 1), one may need to back up to the passing space at (3, 0).

- **If v2 gets them through**, the run continues with v2. Seeing no new Coder turn is a valid outcome.
- **If the pair waits for 15 consecutive ticks**, the controller checks whether both can still reach their goals. If so, it can request a repair. Other robots keep working while the pair waits. A parked robot that gives way must return to its station.
- **If you block the passing space** at (3, 0) before a manual run, the pair has no route. The controller reports the blockage. Use **Reset scenario** to clear your edits and try again.

The other 18 robots take new jobs until the corridor clears, then finish their current trips. After an edit, a robot may get a different first destination if the original one is unreachable.

**Run Demo** adds 13 barriers automatically. Three go in random gaps, eight surround robot 18 at (12, 10), and two sit at (9, 10) and (15, 10). Robot 18 shows ✓ because it is already at its only reachable station. Skipped stops do not count as deliveries.

The normal corridor, its mirror image and the three-pair stress map serve different purposes. The demo uses the first, validation also checks the mirror, and the stress fixture exercises simultaneous encounters. The full three-pair repair remains unverified.

## WebSocket protocol

The browser connects to the same host at /ws. Commands include a unique request ID, current epoch and expected map revision. The controller rejects stale generations. A toggle carries one integer coordinate pair. The editable flag in each snapshot controls the map cursor and click handler. The server rejects edits after launch. The client receives full world.snapshot messages after connection and on changes. Active source is delivered separately.

| Command | Extra fields |
|---|---|
| run, demo, reset | None |
| scenario | scenario equal to learn, fleet, retreat or stress |
| toggle | cell |
| stall, resume | id |

For example, two tabs both see revision 0 during Self-heal setup. The first tab sends the following edit.

```json
{
    "type": "toggle",
    "request_id": "click-3",
    "epoch": 4,
    "map_revision": 0,
    "cell": [1, 4]
}
```

The server accepts the edit and advances the revision.

```json
{
    "type": "command.accepted",
    "request_id": "click-3",
    "epoch": 4,
    "map_revision": 1,
    "tick": 0,
    "result": "accepted"
}
```

The second tab still sends revision 0. It must wait for the latest snapshot before trying again.

```json
{
    "type": "command.rejected",
    "request_id": "click-4",
    "epoch": 4,
    "map_revision": 1,
    "tick": 0,
    "result": "stale"
}
```

After an accepted edit, the browser can redraw the map immediately. Robots plan against the new geometry when you press **Run**. Reconnecting to `/ws` fetches a fresh snapshot. The server sends `source` separately when the installed code changes.

```mermaid
sequenceDiagram
    participant Browser
    participant World
    participant Robot
    Browser->>World: Cell and expected revision
    World->>World: Validate cell
    World-->>Browser: Accepted or rejected
    World-->>Browser: Updated map
    Browser->>World: Run
    World->>Robot: Geometry and revision
    Robot-->>World: Replanned intent
    World-->>Browser: Confirmed snapshot
```

## Inspecting the running module

**Agent Console** opens first. Follow the Coordinator’s instruction, the Coder’s submission, the local checks and the Reviewer’s decision. Click a tool name to expand its JSON. You can see the tool ID, name and input. Reasoning and credentials stay out of this view.

**Active Module** shows which version is running and the request and token counters. In Replay, zero API requests is expected. **Server Events** shows fleet statistics and the technical reasons for a stop. Use the arrow keys to switch tabs. Scroll up to read older events and return to the bottom to follow new ones.

**Active Source** is read-only. Live shows incoming code as the Coder writes it. Replay reveals recorded lines at about 25 ms per line. The submission may contain only a few edits, so its byte and line counts can differ from the assembled **Candidate Source**. The installed version changes only after a successful load. If the workflow fails, the panel returns to the previous source.

Both journals use server UTC (`HH:MM:SS.mmm`). Replay shows the time of this run. The browser measures connection and first-snapshot delays from the start of each connection. Reconnecting preserves scenario time. The agent history keeps the latest 48 entries until reset. Hot-load time includes BEAM checks, loading and smoke tests.
