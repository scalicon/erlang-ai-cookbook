Only exports: forward/1 and backward/1 (direct list heads), resolve_conflict/3.
Args: sorted arbitrary integer IDs, Snapshot, #{horizon=>24,budget=>64,side=>either}.
Budget bounds recursion, never IDs. Snapshot atom keys: width,
height, walls, blocks, robots (participant ID to map with id,pos,goals). Goals
can be empty. Cells [X,Y], east +X, south +Y. Other robots are already in blocks.
adapted_navigation_world:free(Cell,Snapshot) checks bounds, walls and blocks.
Return hold, {escalate,Atom} or {plan,Map} of exactly these IDs to equal-length
lists of 1..24 future cells. Wait or move one orthogonal step. Check every cell.
No sharing or entering another robot's starting cell that tick. Hold if unsafe.
Yield at intersections. Learn tests: 11x7, rows 2..4 open, [4,3] east vs [6,3]
west. Either may wait or yield. Pass safely and finish on row 3 in reversed order.
Also swap IDs. Never enter [5,4] when occupied (ID 100 or -1). Detours around
obstacles are required only in Self-heal. Controller rechecks every frame.
