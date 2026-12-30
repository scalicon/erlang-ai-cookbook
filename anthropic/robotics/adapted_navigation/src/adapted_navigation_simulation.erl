%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_simulation).
-moduledoc "Authoritative world and asynchronous tick barrier.".
-behaviour(gen_server).
-export([start_link/0, init/1, handle_call/3, handle_cast/2, handle_info/2]).

-doc "Start the world owner.".
-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "Initialize the idle Learn world.".
-spec init([]) -> {ok, map()}.
init([]) ->
    monitor(process, adapted_navigation_robot_sup, [{tag, owner_down}]),
    monitor(process, adapted_navigation_code_manager, [{tag, owner_down}]),
    ok = manager({restore, 1}),
    {ok, new(application:get_env(adapted_navigation, initial_map, open_aisle))}.

%% Keep policy changes serialized by the application owner.
-spec manager(term()) -> term().
manager(Request) -> gen_server:call(adapted_navigation_code_manager, Request).

%% Check the current export after hot loading or reset.
-spec can_resolve() -> boolean().
can_resolve() -> erlang:function_exported(adapted_navigation_motion, resolve_conflict, 3).

%% Create a fresh epoch and retire old children.
-spec new(atom()) -> map().
new(Name) ->
    World = adapted_navigation_world:load(Name),

    Epoch = erlang:unique_integer([positive, monotonic]),
    ok = adapted_navigation_robot_sup:replace(Epoch, maps:keys(maps:get(robots, World))),
    Started = adapted_navigation_app:event(info, "Scenario loaded name=~p epoch=~p", [Name, Epoch]),
    World#{
        started_at => Started,
        epoch => Epoch,
        frames => [],
        reservations => 0,
        completed_plans => 0,
        encounters => [],
        resolved => 0,
        moving => 0,
        yielding => [],
        approval => none,
        tick => 0,
        map_revision => 0,
        members => #{},
        ready => #{},
        pending => none,
        running => false,
        demo => false,
        timer => none,
        user_blocks => [],
        stalled => [],
        leg => outbound,
        waits => 0,
        repair => false,
        events => [[Started, <<"Scenario loaded">>]],
        requests => [],
        editable => Name =:= retreat
    }.

-doc "Expose immutable snapshots and serialize operator commands.".
-spec handle_call(term(), term(), map()) -> tuple().
handle_call(snapshot, _, State) ->
    Private = [members, ready, pending, timer, encounters, user_blocks, requests, approval],
    Public = maps:without(Private, State),
    Robots = [
        Robot#{pid => list_to_binary(pid_to_list(Pid))}
     || {Id, Robot} <- lists:sort(maps:to_list(maps:get(robots, State))),
        {_, _, Pid, _} <- [maps:get(Id, maps:get(members, State), undefined)]
    ],
    {reply,
        Public#{
            robots => Robots,
            type => 'world.snapshot',
            capability => can_resolve()
        },
        State};
handle_call(
    #{
        <<"type">> := Action,
        <<"epoch">> := Epoch,
        <<"map_revision">> := Revision,
        <<"request_id">> := Request
    } = Command,
    _,
    #{epoch := Epoch, map_revision := Revision, requests := Recent} = State
) when
    is_binary(Request), byte_size(Request) =< 64
->
    try
        false = lists:member(Request, Recent),
        %% Learn pauses the clock while the provider still owns the demo.
        Demo = maps:get(demo, State),
        Start = lists:member(Action, [<<"scenario">>, <<"demo">>, <<"run">>]),
        case Demo orelse Start of
            true ->
                not maps:get(running, State) orelse throw(busy),
                case manager(status) of
                    #{gate := closed} -> ok;
                    _ when Demo -> throw(busy);
                    _ when Action =:= <<"run">> -> throw(workflow_pending);
                    _ -> throw(rejected)
                end;
            false ->
                ok
        end,
        Next = command(Action, Command, State#{demo => false}),
        {reply, accepted, schedule(Next#{requests => lists:sublist([Request | Recent], 128)})}
    catch
        error:{badmatch, _} -> {reply, rejected, State};
        error:badarg -> {reply, rejected, State};
        throw:Reason -> {reply, Reason, State}
    end;
handle_call(_, _, State) ->
    {reply, stale, State}.

-doc "Ignore unsupported casts.".
-spec handle_cast(term(), map()) -> tuple().
handle_cast(_, State) ->
    {noreply, State}.

-doc "Reject stale generations and collect at most one intent per robot.".
-spec handle_info(term(), map()) -> tuple().
handle_info(
    {request_state, {Epoch, Id, Pid, _} = Context},
    #{epoch := Epoch, members := Members, robots := Robots, ready := Ready} = State
) ->
    case maps:get(Id, adapted_navigation_robot_sup:members(), undefined) of
        Pid ->
            monitor(process, Pid, [{tag, {robot_down, Epoch, Id}}]),
            Pid ! {restore_state, Context, maps:get(Id, Robots)},
            {noreply, State#{
                members => Members#{Id => Context},
                ready => maps:remove(Id, Ready)
            }};
        _ ->
            {noreply, State}
    end;
handle_info({ready, {_, Id, Pid, _} = Context}, #{members := Members, ready := Ready} = State) when
    map_get(Id, Members) =:= Context
->
    {noreply, State#{ready => Ready#{Id => Pid}}};
handle_info({timeout, Token, clock}, #{timer := Token, running := true, pending := none} = State) ->
    {noreply, begin_tick(State#{timer => none})};
handle_info(
    {timeout, Token, {chapter, Next}}, #{timer := Token, demo := true, leg := complete} = State
) ->
    {noreply, chapter(Next, State)};
handle_info({intent, Ref, Pid, Move}, #{pending := {Ref, Waiting, Moves}} = State) when
    is_map_key(Pid, Waiting)
->
    {Id, Rest} = maps:take(Pid, Waiting),
    Updated = State#{pending => {Ref, Rest, Moves#{Id => {Pid, Move}}}},
    case map_size(Rest) of
        0 -> {noreply, finish(Updated)};
        _ -> {noreply, Updated}
    end;
handle_info({deadline, Ref}, #{pending := {Ref, _, _}} = State) ->
    {noreply, finish(State)};
handle_info({candidate, Token, Artifact}, State) ->
    Approved = State#{approval => {Token, Artifact}},
    case manager(status) of
        #{phase := activating} when map_get(repair, State) ->
            {noreply, schedule(Approved)};
        #{phase := activating} ->
            {noreply, begin_tick(Approved#{running => true})};
        _ ->
            {noreply, State}
    end;
handle_info({resolution, Ref, Result}, #{pending := {resolving, Ref, Worker}} = State) ->
    exit(Worker, kill),
    Clean = State#{pending => none},
    case Result of
        [_ | _] = Frames ->
            Count = maps:get(reservations, Clean) + 1,
            Reserved = Clean#{frames => Frames, waits => 0, reservations => Count},
            {noreply, progress(log_event(<<"Joint plan reserved">>, Reserved))};
        _ ->
            {noreply, waiting(Clean)}
    end;
handle_info(
    {{robot_down, Epoch, Id}, _, process, Pid, _}, #{epoch := Epoch, ready := Ready} = State
) when
    map_get(Id, Ready) =:= Pid
->
    {noreply, State#{ready => maps:remove(Id, Ready), frames => []}};
handle_info({owner_down, _, process, _, _}, State) ->
    {stop, owner_lost, State};
handle_info(_, State) ->
    {noreply, State}.

%% Ensure a single active clock.
-spec schedule(map()) -> map().
schedule(#{running := true, timer := none, pending := none} = State) ->
    State#{timer => erlang:start_timer(375, self(), clock)};
schedule(State) ->
    State.

%% Send identical geometry to each ready instance.
-spec begin_tick(map()) -> map().
begin_tick(#{approval := {Token, Artifact}} = State) ->
    Clean = State#{approval => none},
    Install = {install, context(State), Token, Artifact},
    case manager(Install) of
        ok ->
            Active = Clean#{repair => false, waits => 0},
            begin_tick(log_event(<<"Activated new policy / provider closed">>, Active));
        denied ->
            log_event(<<"Activation rejected">>, stop_clock(Clean))
    end;
%% Pick one free cell in each of three gaps between delivery routes.
begin_tick(#{scenario := retreat, demo := true, tick := 0, map_revision := Revision} = State) when
    Revision < 3
->
    Cell =
        case Revision of
            0 -> [6, 4 + rand:uniform(5)];
            1 -> [7 + rand:uniform(4), 6];
            2 -> [19, 4 + rand:uniform(5)]
        end,
    schedule(toggle(Cell, State));
%% Close a ring around R18, then place two separate obstacles on the same row.
begin_tick(#{scenario := retreat, demo := true, tick := 0, map_revision := Revision} = State) when
    Revision < 13
->
    Ring = [{-1, -1}, {0, -1}, {1, -1}, {1, 0}, {1, 1}, {0, 1}, {-1, 1}, {-1, 0}],
    {DX, DY} = lists:nth(Revision - 2, Ring ++ [{-3, 0}, {3, 0}]),
    #{robots := #{18 := #{pos := [X, Y]}}} = State,
    schedule(toggle([X + DX, Y + DY], State));
begin_tick(#{repair := true} = State) ->
    case manager(status) of
        #{gate := closed} -> stop_clock(State);
        _ -> collect(State, [7, 14])
    end;
begin_tick(State) ->
    collect(State, []).

%% Leave the incident pair in place while unrelated deliveries proceed.
-spec collect(map(), list()) -> map().
collect(#{ready := Ready, stalled := Stalled} = State, Held) ->
    Ref = make_ref(),
    Waiting =
        #{Pid => Id || {Id, Pid} <- maps:to_list(Ready), not lists:member(Id, Held ++ Stalled)},
    Geometry = maps:with([width, height, walls, blocks, map_revision, scenario, tick], State),
    Snapshot = Geometry#{
        occupied => [Pos || #{pos := Pos} <- maps:values(maps:get(robots, State))]
    },
    [Pid ! {request_intent, Ref, Snapshot} || Pid <- maps:keys(Waiting)],
    erlang:send_after(100, self(), {deadline, Ref}),
    State#{pending => {Ref, Waiting, #{}}}.

%% Commit all validated positions together.
-spec finish(map()) -> map().
finish(#{pending := {Ref, _, Moves}, ready := Ready, robots := Robots, tick := Tick} = State) ->
    Current = adapted_navigation_robot_sup:members(),
    Valid =
        #{
            Id => Cell
         || {Id, {Pid, Cell}} <- maps:to_list(Moves),
            maps:get(Id, Ready, undefined) =:= Pid,
            maps:get(Id, Current, undefined) =:= Pid,
            is_process_alive(Pid)
        },
    {Proposals, Targets, Reserved} = reserved(State, Valid),
    #{scenario := Scenario, frames := Remaining} = Reserved,
    Passing = Scenario =:= retreat andalso Remaining =/= [],
    Groups = adapted_navigation_conflict:groups(State, Proposals),
    Arrivals = maps:map(
        fun(Id, #{goals := Goals, pos := Pos} = Robot) ->
            Cell = maps:get(Id, Targets),
            Unreachable =
                Scenario =/= fleet andalso (Scenario =/= retreat orelse Id =:= 7 orelse Id =:= 14) andalso
                    Goals =/= [] andalso maps:get(Id, Valid, none) =:= Pos,
            Moved = Robot#{
                previous_pos => Pos,
                pos => Cell,
                unreachable => Unreachable,
                blocked => Cell =/= maps:get(Id, Proposals, Cell)
            },
            %% Crossing a destination during a reserved maneuver is not an arrival.
            case Passing andalso (Id =:= 7 orelse Id =:= 14) of
                true -> Moved;
                false -> advance(Moved)
            end
        end,
        Robots
    ),
    logger:allow(debug, adapted_navigation_app) andalso
        adapted_navigation_app:event(debug, "Tick ~p positions=~p", [
            Tick + 1, maps:map(fun(_, Robot) -> maps:get(pos, Robot) end, Arrivals)
        ]),
    {Next, Progress} = jobs(Arrivals, Reserved#{tick => Tick + 1}),
    maps:foreach(fun(Id, Pid) -> Pid ! {commit, Ref, maps:get(Id, Next)} end, Ready),
    Committed = Progress#{pending => none, robots => Next},
    Changed = traffic(Committed, Groups, Robots),
    %% Background deliveries replan independently of the corridor's wait counter.
    Participants =
        case Scenario of
            retreat -> maps:with([7, 14], Next);
            _ -> Next
        end,
    Blocked = lists:any(fun(#{blocked := Flag}) -> Flag end, maps:values(Participants)),
    case Remaining =:= [] andalso not maps:get(repair, State) andalso Blocked of
        true when Scenario =:= retreat ->
            conflict(Changed, [Ids || Ids <- Groups, not ordsets:is_disjoint([7, 14], Ids)]);
        true ->
            conflict(Changed, Groups);
        false ->
            progress(Changed)
    end.

%% Track connected groups until every member has moved and no reservation remains.
-spec traffic(map(), list(), map()) -> map().
traffic(#{robots := Robots, encounters := Previous} = State, Groups, Before) ->
    #{frames := Frames, stalled := Stalled} = State,
    Moved = [
        Id
     || #{id := Id, pos := Pos} <- maps:values(Robots),
        Pos =/= maps:get(pos, maps:get(Id, Before))
    ],
    Active = [Id || #{id := Id, goals := [_ | _]} <- maps:values(Before)],
    Busy = ordsets:from_list(
        lists:append(Groups) ++ lists:append([maps:keys(Frame) || Frame <- Frames])
    ),
    Pending = lists:foldl(
        fun(Ids, Open) ->
            {Related, Other} = lists:partition(
                fun({Members, _}) -> not ordsets:is_disjoint(Ids, Members) end, Open
            ),
            Members = ordsets:union([Ids | [Group || {Group, _} <- Related]]),
            Waiting = ordsets:union([Ids | [PendingIds || {_, PendingIds} <- Related]]),
            [{Members, Waiting} | Other]
        end,
        Previous,
        Groups
    ),
    Updated = [{Ids, Waiting -- Moved} || {Ids, Waiting} <- Pending],
    {Done, Open} = lists:partition(
        fun({Ids, Waiting}) ->
            Waiting =:= [] andalso ordsets:is_disjoint(Ids, Busy)
        end,
        Updated
    ),
    Summary = State#{
        encounters => Open,
        resolved => maps:get(resolved, State) + length(Done),
        moving => length(Moved),
        yielding => Active -- (Moved ++ Stalled)
    },
    case State of
        #{scenario := fleet} ->
            lists:foldl(fun log_traffic/2, Summary, Done);
        #{scenario := retreat, repair := false} ->
            case [7, 14] -- Moved of
                [7, 14] -> Summary;
                _ -> Summary#{waits => 0}
            end;
        _ ->
            Summary
    end.

%% Report one completed Scale encounter.
-spec log_traffic(tuple(), map()) -> map().
log_traffic({Ids, _}, State) ->
    Names = [io_lib:format("R~2..0B", [Id]) || Id <- Ids],
    Label = [<<"Traffic coordinated · "/utf8>>, lists:join(" / ", Names)],
    log_event(iolist_to_binary(Label), State).

%% Rotate completed jobs only upon arrival.
-spec advance(map()) -> map().
advance(#{goals := [Cell | Rest], pos := Cell, task := Task, repeat := Repeat} = Robot) ->
    Goals =
        case Repeat of
            true -> Rest ++ [Cell];
            false -> Rest
        end,
    Robot#{goals => Goals, task => Task + 1};
advance(Robot) ->
    Robot.

%% Bound the visible journal.
-spec log_event(binary(), map()) -> map().
log_event(<<"Joint plan reserved">>, #{scenario := fleet} = State) ->
    State;
log_event(Message, #{events := Events, tick := Tick} = State) ->
    Entry = <<(integer_to_binary(Tick))/binary, "   ", Message/binary>>,
    Level =
        case Message of
            <<"Traffic coordinated", _/binary>> -> debug;
            <<"Activation rejected">> -> error;
            <<"Scale stalled", _/binary>> -> warning;
            _ -> info
        end,
    Printable = binary:replace(Entry, <<"·"/utf8>>, <<"-">>, [global]),
    Time = adapted_navigation_app:event(Level, "Tick ~ts", [Printable]),
    State#{events => lists:sublist([[Time, Entry] | Events], 100)}.

%% Invalidate queued timers.
-spec stop_clock(map()) -> map().
stop_clock(State) ->
    State#{running => false, demo => false, timer => none}.

%% Handle controls at tick boundaries.
-spec command(binary(), map(), map()) -> map().
command(_, _, #{pending := Pending}) when Pending =/= none -> throw(busy);
command(<<"run">>, _, #{leg := complete}) ->
    throw(rejected);
command(<<"run">>, _, State) ->
    log_event(<<"Run">>, State#{running => true, editable => false});
command(<<"demo">>, _, _) ->
    (restore(open_aisle))#{running => true, demo => true};
command(<<"reset">>, _, #{scenario := Name}) ->
    restore(Name);
command(<<"scenario">>, #{<<"scenario">> := Name}, #{scenario := Current}) ->
    Scenarios = #{
        <<"learn">> => open_aisle,
        <<"fleet">> => fleet,
        <<"retreat">> => retreat,
        <<"stress">> => retreat_stress
    },
    case maps:get(Name, Scenarios, unknown) of
        Current ->
            throw(rejected);
        retreat when Current =:= retreat_stress -> throw(rejected);
        open_aisle ->
            restore(open_aisle);
        unknown ->
            throw(requires_v2);
        Next ->
            can_resolve() orelse
                throw(requires_v2),
            case {Next, manager(status)} of
                {fleet, #{mode := <<"replay">>, version := 3}} -> restore(fleet);
                _ -> new(Next)
            end
    end;
command(Action, #{<<"id">> := Id}, #{robots := Robots, stalled := Stalled} = State) when
    is_map_key(Id, Robots), Action =:= <<"stall">> orelse Action =:= <<"resume">>
->
    Others = lists:delete(Id, Stalled),
    Updated =
        case Action of
            <<"stall">> -> [Id | Others];
            _ -> Others
        end,
    State#{stalled => Updated};
command(<<"toggle">>, _, #{editable := false}) ->
    throw(rejected);
command(<<"toggle">>, #{<<"cell">> := Cell}, State) ->
    toggle(Cell, State);
command(_, _, _) ->
    throw(invalid).

%% Reset only the active scenario, keeping its prerequisite policy.
-spec restore(atom()) -> map().
restore(Name) ->
    Version =
        case Name of
            open_aisle -> 1;
            _ -> 2
        end,
    ok = manager({restore, Version}),
    new(Name).

%% Check occupancy and preserve built-in obstacles for both input paths.
-spec toggle(list(), map()) -> map().
toggle(Cell, #{blocks := Blocks, user_blocks := User} = State) ->
    #{robots := Robots, map_revision := Revision} = State,
    #{gate := closed} = manager(status),
    Removing = lists:member(Cell, User),
    true = Removing orelse adapted_navigation_world:free(Cell, State),
    false = lists:any(fun(#{pos := Pos}) -> Pos =:= Cell end, maps:values(Robots)),
    {Next, Editable, Event} =
        case Removing of
            true -> {Blocks -- [Cell], User -- [Cell], <<"Obstacle removed">>};
            false -> {[Cell | Blocks], [Cell | User], <<"Obstacle added">>}
        end,
    log_event(Event, State#{blocks => Next, user_blocks => Editable, map_revision => Revision + 1}).

%% Bind a proposal and its activation to the same world state.
-spec context(map()) -> tuple().
context(#{epoch := Epoch, map_revision := Revision, stalled := Stalled} = State) ->
    Position =
        case State of
            #{repair := true, robots := Robots} ->
                [maps:with([pos, goals], maps:get(Id, Robots)) || Id <- [7, 14]];
            #{tick := Tick} ->
                Tick
        end,
    {Epoch, Revision, Position, Stalled}.

%% Revalidate the full synchronized frame before use.
-spec reserved(map(), map()) -> tuple().
reserved(#{frames := []} = State, Valid) ->
    {Valid, adapted_navigation_conflict:reserve(State, Valid), State};
reserved(#{frames := [Frame | Rest]} = State, Valid) ->
    Members = maps:keys(Frame),
    Protected = lists:append([maps:values(Step) || Step <- [Frame | Rest]]),
    Other = maps:filter(fun(_, Cell) -> not lists:member(Cell, Protected) end, Valid),
    Combined = maps:merge(Other, Frame),
    Checked = adapted_navigation_conflict:reserve(State, Combined),
    case
        maps:with(Members, Checked) =:= Frame andalso
            map_size(maps:with(Members, Valid)) =:= length(Members)
    of
        true when Rest =:= [], Members =/= [] ->
            Count = maps:get(completed_plans, State) + 1,
            {Combined, Checked, State#{frames => [], completed_plans => Count}};
        true ->
            {Combined, Checked, State#{frames => Rest}};
        false ->
            reserved(State#{frames => []}, maps:without(Members, Valid))
    end.

%% Resolve in a bounded worker only when the export actually exists.
-spec conflict(map(), list()) -> map().
conflict(#{scenario := Scenario} = State, Groups) ->
    case can_resolve() of
        false when Scenario =/= open_aisle ->
            log_event(<<"Learn required before this scenario">>, stop_clock(State));
        false ->
            Missing = log_event(<<"Conflict detected · Capability missing"/utf8>>, State),
            request_policy(Missing);
        true ->
            Parent = self(),
            Ref = make_ref(),
            Snapshot = maps:with([scenario, width, height, walls, blocks, robots], State),
            Worker = spawn_opt(
                fun() ->
                    Frames = lists:foldl(
                        fun(Ids, Acc) -> combine(Ids, Snapshot, Acc) end, [], Groups
                    ),
                    Parent ! {resolution, Ref, Frames}
                end,
                [{max_heap_size, 1000000}]
            ),
            erlang:send_after(100, self(), {resolution, Ref, timeout}),
            State#{pending => {resolving, Ref, Worker}, frames => []}
    end.

%% Check each group independently and reject conflicting combined reservations.
-spec combine(list(), map(), list()) -> list().
combine(Ids, Snapshot, Acc) ->
    Plan = adapted_navigation_conflict:propose(Ids, Snapshot, #{
        horizon => 24, budget => 64, side => either
    }),
    case adapted_navigation_conflict:plan(Snapshot, Ids, Plan) of
        {ok, Frames} ->
            Merged = lists:zipwith(fun maps:merge/2, Acc, Frames, {pad, {#{}, #{}}}),
            case valid_frames(Snapshot, Merged) of
                true -> Merged;
                false -> Acc
            end;
        rejected ->
            Acc
    end.

%% Recheck time-indexed occupancy across groups.
-spec valid_frames(map(), list()) -> boolean().
valid_frames(_, []) ->
    true;
valid_frames(#{robots := Robots} = World, [Moves | Rest]) ->
    Approved = adapted_navigation_conflict:reserve(World, Moves),
    Next = maps:map(fun(Id, Robot) -> Robot#{pos => maps:get(Id, Approved)} end, Robots),
    Moves =:= maps:with(maps:keys(Moves), Approved) andalso
        valid_frames(World#{robots => Next}, Rest).

%% Create the return job only after both arrivals.
-spec jobs(map(), map()) -> tuple().
jobs(
    #{1 := #{goals := []} = First, 2 := #{goals := []} = Second} = Robots,
    #{scenario := open_aisle, leg := outbound} = State
) ->
    {
        Robots#{1 => First#{goals => [[1, 3]]}, 2 => Second#{goals => [[9, 3]]}},
        log_event(<<"Return trip / Offline">>, State#{leg => returning})
    };
jobs(#{1 := #{goals := []}, 2 := #{goals := []}} = Robots, #{scenario := open_aisle} = State) ->
    {Robots, State#{leg => complete}};
jobs(
    #{7 := #{goals := []}, 14 := #{goals := []}} = Robots,
    #{scenario := retreat, leg := outbound} = State
) ->
    {Robots, log_event(<<"Corridor clear / finishing deliveries">>, State#{leg => finishing})};
jobs(Robots, #{scenario := retreat, leg := outbound} = State) ->
    CheckStops = maps:get(tick, State) =:= 1 andalso maps:get(user_blocks, State) =/= [],
    Background = maps:without([7, 14], Robots),
    Assign = fun(Id, #{pos := Pos, goals := Goals} = Robot, {Fleet, World} = Acc) ->
        case Goals of
            [] when not is_map_key(enclosed, Robot) ->
                {replenish(Id, Fleet, World), World};
            [Stop] when CheckStops ->
                case adapted_navigation_router:route(Pos, Stop, World) of
                    [] ->
                        Note = io_lib:format("R~B / skipped unreachable stop ~w", [Id, Stop]),
                        {replenish(Id, Fleet, World), log_event(iolist_to_binary(Note), World)};
                    _ ->
                        Acc
                end;
            _ ->
                Acc
        end
    end,
    maps:fold(Assign, {Robots, State}, maps:iterator(Background, ordered));
jobs(Robots, State) ->
    {Robots, State}.

%% Assign a deterministic reachable destination beyond the initial queue.
-spec replenish(integer(), map(), map()) -> map().
replenish(Id, Robots, #{width := Width, height := Height} = World) ->
    #{pos := Position, task := Task} = Robot = maps:get(Id, Robots),
    Used = [Goal || #{goals := [Goal | _]} <- maps:values(Robots)],
    Seed = rand:seed_s(exsss, {42, Id, Task}),
    {Offset, _} = rand:uniform_s(Width * Height, Seed),
    %% Skip across rows instead of filling the first accessible row with parked robots.
    Stride = 37,
    Cells = [
        [Index rem Width, Index div Width]
     || Step <- lists:seq(0, Width * Height - 1),
        Index <- [(Step * Stride + Offset) rem (Width * Height)]
    ],
    Available = fun(Cell) ->
        adapted_navigation_world:free(Cell, World) andalso
            adapted_navigation_world:distance(Cell, Position) >= 8 andalso
            lists:all(
                fun(Other) ->
                    adapted_navigation_world:distance(Cell, Other) >= 3
                end,
                Used ++ maps:get(blocks, World)
            ) andalso
            adapted_navigation_router:route(Position, Cell, World) =/= []
    end,
    case lists:search(Available, Cells) of
        {value, Destination} ->
            Robots#{Id => Robot#{goals => [Destination]}};
        false ->
            Robots#{Id => Robot#{goals => [], enclosed => true, at_station => true}}
    end.

%% Advance only after observable chapter milestones.
-spec progress(map()) -> map().
progress(#{scenario := open_aisle, leg := complete} = State) ->
    finish_chapter(fleet, <<"Learn complete">>, State);
progress(#{scenario := fleet, tick := Tick} = State) ->
    case delivered(State) of
        true ->
            finish_chapter(retreat, <<"Scale complete">>, State);
        false when Tick >= 160 ->
            log_event(<<"Scale stalled / unfinished deliveries">>, stop_clock(State));
        false ->
            schedule(State)
    end;
progress(#{scenario := retreat} = State) ->
    case delivered(State) of
        true -> log_event(<<"Reachable deliveries complete">>, stop_clock(State#{leg => complete}));
        false -> schedule(State)
    end;
progress(State) ->
    schedule(State).

-spec delivered(map()) -> boolean().
delivered(#{robots := Robots, frames := Frames}) ->
    Frames =:= [] andalso
        lists:all(fun(#{goals := Goals}) -> Goals =:= [] end, maps:values(Robots)).

%% Keep the final positions visible while the last move animates.
-spec finish_chapter(atom(), binary(), map()) -> map().
finish_chapter(Next, Message, State) ->
    Complete = log_event(Message, State#{leg => complete, moving => 0, yielding => []}),
    case maps:get(demo, State) of
        true -> Complete#{timer => erlang:start_timer(1500, self(), {chapter, Next})};
        false -> stop_clock(Complete)
    end.

%% Replace the fleet while retaining the loaded module.
-spec chapter(atom(), map()) -> map().
chapter(Name, #{events := Events}) ->
    History =
        case Name of
            fleet -> [];
            _ -> Events
        end,
    Next = (new(Name))#{running => true, demo => true, editable => false, events => History},
    schedule(log_event(atom_to_binary(Name), Next)).

%% Classify persistent corridor waits without supplying the search path.
-spec waiting(map()) -> map().
waiting(#{scenario := retreat, robots := #{7 := A, 14 := B}, waits := Count} = State) ->
    #{blocked := Left, goals := GoalsA} = A,
    #{blocked := Right, goals := GoalsB} = B,
    case (Left andalso (Right orelse GoalsB =:= [])) orelse (Right andalso GoalsA =:= []) of
        false -> schedule(State#{waits => 0});
        true when Count =:= 14 -> check_route(A, B, State#{waits => 15});
        true -> schedule(State#{waits => Count + 1})
    end;
waiting(State) ->
    progress(State).

%% Escalate only a solvable incident. A sealed corridor needs a map change.
-spec check_route(map(), map(), map()) -> map().
check_route(#{pos := A, goals := GA}, #{pos := B, goals := GB}, State) ->
    Goals = {adapted_navigation_conflict:target(A, GA), adapted_navigation_conflict:target(B, GB)},
    case adapted_navigation_conflict:reachability({A, B}, Goals, State) of
        {unreachable, _} ->
            schedule(log_event(<<"No joint route / operator action required">>, State));
        {reachable, _} ->
            Held = log_event(<<"Unresolved conflict · Adaptation required"/utf8>>, State),
            case manager(status) of
                #{version := 2} -> request_policy(Held#{repair => true});
                _ -> schedule(Held)
            end
    end.

%% Open a single workflow on a confirmed incident in the configured provider mode.
-spec request_policy(map()) -> map().
request_policy(State) ->
    Snapshot = maps:with([width, height, walls, blocks, robots], State),
    case manager({incident, context(State), Snapshot}) of
        ok when map_get(repair, State) ->
            schedule(log_event(<<"Coordinator / R7 and R14 held / fleet running">>, State));
        ok ->
            log_event(<<"Coordinator / incident received">>, State#{running => false});
        _ ->
            stop_clock(State)
    end.
