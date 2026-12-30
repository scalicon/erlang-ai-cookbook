%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_code_manager).
-moduledoc "Workflow admission, accounting and serialized code activation.".
-behaviour(gen_server).
-ifdef(TEST).
-export([load_version/3]).
-endif.
-export([start_link/0, init/1, handle_call/3, handle_cast/2, handle_info/2]).

-doc "Start with Live admission closed.".
-spec start_link() -> gen_server:start_ret().
start_link() ->
    gen_server:start_link({local, ?MODULE}, ?MODULE, [], []).

-doc "Identify the active module without reading any credential.".
-spec init([]) -> {ok, map()}.
init([]) ->
    Model = list_to_binary(os:getenv("ANTHROPIC_MODEL", "claude-sonnet-5-6")),
    Version =
        case erlang:function_exported(adapted_navigation_motion, resolve_conflict, 3) of
            true -> 2;
            false -> 1
        end,
    {ok, Source} = file:read_file("/app/src/adapted_navigation_motion.erl"),
    {adapted_navigation_motion, Beam, _} = code:get_object_code(adapted_navigation_motion),
    BeamHash = crypto:hash(sha256, Beam),
    Base = #{
        source => Source,
        beam => Beam,
        source_hash => crypto:hash(sha256, Source),
        beam_hash => BeamHash
    },
    {ok,
        reset_workflow(#{
            artifacts => #{1 => Base},
            activation => 0,
            by_role => #{},
            version => Version,
            gate => closed,
            phase => idle,
            model => Model,
            mode => list_to_binary(os:getenv("MODE", "offline")),
            requests => 0,
            input => 0,
            output => 0,
            digest => binary:encode_hex(BeamHash)
        })}.

%% Clear per-incident data without resetting session quotas or changing installed code.
-spec reset_workflow(map()) -> map().
reset_workflow(State) ->
    State#{
        workflow_requests => 0,
        attempts => 0,
        failure => null,
        review_note => null,
        validation => null,
        stages => []
    }.

-doc "Bind admission to one controller and one workflow.".
-spec handle_call(term(), term(), map()) -> tuple().
handle_call(source, _, #{artifacts := Artifacts, version := Version} = State) ->
    {reply, maps:get(source, maps:get(Version, Artifacts, #{}), <<>>), State};
handle_call({restore, Target}, {Owner, _}, #{artifacts := Artifacts, version := Version} = State) ->
    Clean = reset_workflow(State#{timeline => [], tool_calls => []}),
    case Owner =:= whereis(adapted_navigation_simulation) andalso is_map_key(Target, Artifacts) of
        false -> {reply, denied, State};
        true when Target =:= Version -> {reply, ok, close(installed_phase(Target), Clean)};
        true -> load_version(Target, maps:get(Target, Artifacts), Clean)
    end;
handle_call({tool, Token, Phase, Tool}, _, #{token := Token, phase := Phase} = State) ->
    Calls = maps:get(tool_calls, State, []),
    {reply, ok, entry(tool, length(Calls), State#{tool_calls => Calls ++ [Tool]})};
handle_call(View, _, State) when View =:= status; View =:= console ->
    Policy = [version, technical, failure, review_note, validation, stages, activation, digest],
    Session = [gate, phase, model, mode, requests, attempts, input, output, by_role],
    Extra =
        case View of
            console -> [preview, timeline, tool_calls];
            status -> []
        end,
    Public = maps:with(Policy ++ Session ++ Extra, State),
    Elapsed =
        case maps:get(gate, State) of
            closed -> 0;
            _ -> (now_ms() - maps:get(stage_start, State)) div 1000
        end,
    {reply, Public#{elapsed => Elapsed}, State};
handle_call(
    {incident, Context, Snapshot},
    {Owner, _},
    #{
        mode := Mode,
        version := Version,
        artifacts := Artifacts,
        gate := closed,
        phase := Phase,
        model := Model
    } = State
) when
    is_map_key(Version, Artifacts),
    ((Version =:= 1 andalso Phase =:= idle) orelse (Version =:= 2 andalso Phase =:= active))
->
    Base = maps:get(source, maps:get(Version, Artifacts)),
    Admission =
        case {Owner =:= whereis(adapted_navigation_simulation), Mode} of
            {true, <<"replay">>} ->
                Replay = adapted_navigation_replay,
                Chapter = maps:get(Version, #{1 => learn, 2 => self_heal}),
                case Replay:load(Chapter, Base) of
                    {ok, Captured} -> {local, replay, Captured};
                    _ -> unavailable
                end;
            {true, <<"live">>} when byte_size(Model) > 0 -> {open, Model, []};
            _ ->
                denied
        end,
    case Admission of
        denied ->
            {reply, denied, State};
        {Gate, Provider, Turns} ->
            Token = make_ref(),
            monitor(process, Owner),
            erlang:send_after(480000, self(), {expire, Token}),
            gen_statem:cast(
                adapted_navigation_coordinator,
                {start, Token, Snapshot#{base => Base, version => Version}, Provider}
            ),
            Start = now_ms(),
            {reply, ok, (reset_workflow(State))#{
                owner => Owner,
                token => Token,
                context => Context,
                gate => Gate,
                seen => #{},
                turns => Turns,
                phase => detected,
                stage_start => Start,
                deadline => Start + 480000
            }};
        _ ->
            {reply, unavailable, (entry(unavailable, null, State))#{
                phase => unavailable, failure => <<"No verified Replay capture">>
            }}
    end;
handle_call(
    {next, Token, Role, Phase},
    _,
    #{token := Token, phase := Phase, gate := local, turns := Turns} = State
) ->
    Replay = adapted_navigation_replay,
    case Replay:next(Role, Phase, Turns) of
        {ok, Response, Rest} -> {reply, {ok, Response}, State#{turns => Rest}};
        _ -> {reply, unavailable, close(failed, State#{failure => <<"Replay turn unavailable">>})}
    end;
handle_call(
    {consume, Token, Role, Worker},
    {Worker, _},
    #{
        token := Token,
        gate := open,
        deadline := Deadline,
        requests := Sent,
        workflow_requests := Used,
        attempts := Attempts,
        phase := Phase,
        owner := Owner
    } = State
) ->
    Remaining = Deadline - now_ms(),
    Allowed = adapted_navigation_agent_tools:tools(Role, Phase),
    %% A revision adds one prior review to the normal sequence of sends.
    Revised = is_binary(maps:get(review_note, State, null)),
    Available =
        case {Phase, Revised, Used, Attempts} of
            {detected, false, 0, _} ->
                true;
            {drafting, false, _, _} ->
                Used =:= Attempts + 1 andalso Attempts < 3 andalso Sent < 19;
            {drafting, true, 3, 1} ->
                Sent < 19;
            {reviewing, false, _, _} when Used =:= Attempts + 1, Attempts > 0 ->
                maps:get(validation, State) =:= passed;
            {reviewing, true, 4, 2} ->
                maps:get(validation, State) =:= passed;
            _ ->
                false
        end,
    case
        Remaining > 0 andalso Sent < 20 andalso Used < 5 andalso Available andalso Allowed =/= [] andalso
            Owner =:= whereis(adapted_navigation_simulation) andalso
            not maps:is_key(worker, State)
    of
        true ->
            {reply, {granted, Remaining}, State#{
                worker => Worker,
                role => Role,
                by_role => increment(Role, 1, #{}, State),
                requests => Sent + 1,
                workflow_requests => Used + 1
            }};
        false ->
            {reply, denied, State}
    end;
handle_call({response, Token, Reply}, {Worker, _}, #{worker := Worker, token := Token} = State) ->
    account(Reply, maps:remove(worker, State));
%% A first-pass rejection leaves exactly two slots for a correction and its review.
handle_call(
    {changes, Token, Message},
    _,
    #{
        token := Token,
        phase := reviewing,
        validation := passed
    } = Prior
) when is_binary(Message), byte_size(Message) > 0, byte_size(Message) =< 1024 ->
    State = entry(changes, Message, Prior),
    Now = now_ms(),
    case State of
        #{gate := open, attempts := 1, workflow_requests := 3, requests := Sent} when Sent =< 18 ->
            case Now < maps:get(deadline, State) of
                true ->
                    {reply, revise, State#{
                        phase => changes, validation => null, review_note => Message
                    }};
                false ->
                    {reply, stop, close(expired, State#{failure => Message})}
            end;
        _ ->
            {reply, stop, close(rejected, State#{failure => <<"Reviewer: ", Message/binary>>})}
    end;
handle_call(
    {approved, Token, Hash, BeamHash},
    _,
    #{token := Token, phase := reviewing, validation := passed} = State
) ->
    {reply, ok, (entry(approved, binary:encode_hex(Hash), State))#{
        phase => activating, approved => {Hash, BeamHash}
    }};
handle_call({validation, Token, Number, Verdict}, _, #{token := Token} = State) ->
    Checked = (entry(validation, Verdict, State))#{
        validation => Verdict, attempts => Number, stages => [Verdict | maps:get(stages, State)]
    },
    SourceErrors = [
        invalid_size, parse, forbidden_syntax_or_call, compile_or_warning, beam_contract
    ],
    Behavior = [
        baseline_smoke,
        bilateral_pass,
        alternate_lane,
        reverse_trip,
        corridor,
        yield_return,
        occupied_cell
    ],
    case lists:member(Verdict, [passed | SourceErrors ++ Behavior]) of
        true when Verdict =/= passed, is_binary(map_get(review_note, State)) ->
            {reply, stop,
                close(rejected, Checked#{
                    failure => <<"Revision failed: ", (atom_to_binary(Verdict))/binary>>
                })};
        true ->
            {reply, ok, Checked};
        false ->
            {reply, stop,
                close(failed, Checked#{
                    failure => <<"Local validator stopped: ", (atom_to_binary(Verdict))/binary>>
                })}
    end;
handle_call(
    {replay_preview, Token, Prefix}, _, #{token := Token, phase := drafting, gate := local} = State
) when
    is_binary(Prefix), byte_size(Prefix) =< 16384
->
    {reply, ok, State#{preview => Prefix}};
handle_call(
    {candidate_source, Token, Source}, From, #{token := Token, phase := drafting} = State
) when is_binary(Source) ->
    Lines = length(binary:split(Source, <<"\n">>, [global, trim])),
    handle_call({stage, Token, validating}, From, (entry(submitted, Lines, State))#{
        preview => Source
    });
handle_call({stage, Token, Phase}, _, #{token := Token, phase := Previous} = State) when
    Previous =:= detected, Phase =:= detected;
    Previous =:= detected, Phase =:= drafting;
    Previous =:= changes, Phase =:= drafting;
    Previous =:= drafting, Phase =:= validating;
    Previous =:= validating, Phase =:= drafting;
    Previous =:= validating, Phase =:= reviewing, map_get(validation, State) =:= passed
->
    Current =
        case Phase of
            drafting -> maps:remove(preview, State);
            _ -> State
        end,
    {reply, ok, (entry(Phase, null, Current))#{
        phase => Phase, stage_start => now_ms(), stages => [Phase | maps:get(stages, State)]
    }};
handle_call(
    {install, Context, Token, Artifact},
    {Owner, _},
    #{
        context := Context,
        token := Token,
        owner := Owner,
        phase := activating,
        approved := {SourceHash, BeamHash},
        deadline := Deadline
    } = State
) ->
    case
        maps:get(source_hash, Artifact, none) =:= SourceHash andalso
            maps:get(beam_hash, Artifact, none) =:= BeamHash andalso
            maps:get(turns, State, []) =:= [] andalso now_ms() < Deadline andalso
            Owner =:= whereis(adapted_navigation_simulation)
    of
        true -> load_version(maps:get(version, State) + 1, Artifact, State);
        false -> {reply, denied, close(expired, State)}
    end;
handle_call(cancel, {Owner, _}, #{owner := Owner} = State) ->
    {reply, ok, close(cancelled, State)};
handle_call(_, _, State) ->
    {reply, denied, State}.

%% Record each provider response once.
-spec account(term(), map()) -> tuple().
account(
    {ok, #{id := Id, usage := Usage}}, #{seen := Seen, phase := Phase, attempts := Attempts} = State
) when
    not is_map_key(Id, Seen)
->
    Increment =
        case Phase of
            drafting -> 1;
            _ -> 0
        end,
    {reply, ok, State#{
        seen => Seen#{Id => true},
        by_role => increment(maps:get(role, State), 0, Usage, State),
        attempts => Attempts + Increment,
        input => maps:get(input, State) + maps:get(<<"input_tokens">>, Usage, 0),
        output => maps:get(output, State) + maps:get(<<"output_tokens">>, Usage, 0)
    }};
account({error, {http, Status, Category}}, State) when is_integer(Status) ->
    {reply, denied,
        close(failed, State#{
            failure =>
                <<"HTTP ", (integer_to_binary(Status))/binary, " / ",
                    (atom_to_binary(Category))/binary>>
        })};
account({error, Reason}, State) when is_atom(Reason) ->
    {reply, denied, close(failed, State#{failure => atom_to_binary(Reason)})};
account(_, State) ->
    {reply, denied, close(failed, State)}.

%% Load only the byte sequence bound to the validated source.
-spec load_version(integer(), map(), map()) -> tuple().
load_version(
    Version,
    #{source := Source, source_hash := SourceHash, beam := Beam, beam_hash := BeamHash},
    State
) ->
    Started = erlang:monotonic_time(microsecond),
    Safe =
        crypto:hash(sha256, Source) =:= SourceHash andalso crypto:hash(sha256, Beam) =:= BeamHash andalso
            erlang:system_info(atom_limit) - erlang:system_info(atom_count) > 50000 andalso
            byte_size(Source) =< 16384 andalso byte_size(Beam) < 96000 andalso
            Version >= 1 andalso Version =< 3 andalso
            code:soft_purge(adapted_navigation_motion) andalso reserve_build(Version, BeamHash),
    case Safe andalso code:load_binary(adapted_navigation_motion, "validated", Beam) of
        {module, adapted_navigation_motion} ->
            true =
                (Version > 1) =:=
                    erlang:function_exported(adapted_navigation_motion, resolve_conflict, 3),
            [1, 2] = adapted_navigation_motion:forward([[1, 2]]),
            [1, 2] = adapted_navigation_motion:backward([[1, 2]]),
            Phase = installed_phase(Version),
            Saved = maps:get(artifacts, State),
            Artifact = #{
                source => Source, beam => Beam, source_hash => SourceHash, beam_hash => BeamHash
            },
            {reply, ok,
                close(Phase, State#{
                    load_us => erlang:monotonic_time(microsecond) - Started,
                    version => Version,
                    technical => false,
                    artifacts => Saved#{Version => Artifact},
                    activation => maps:get(activation, State) + 1,
                    digest => binary:encode_hex(BeamHash)
                })};
        _ ->
            {reply, denied, close(rejected, State)}
    end.

%% The baseline awaits Learn. Later versions are ready to resolve conflicts.
-spec installed_phase(integer()) -> idle | active.
installed_phase(1) -> idle;
installed_phase(_) -> active.

%% Use a monotonic common deadline.
-spec now_ms() -> integer().
now_ms() -> erlang:monotonic_time(millisecond).

%% Keep short-lived transitions visible between WebSocket snapshots.
-spec entry(atom(), term(), map()) -> map().
entry(Action, Detail, State) ->
    %% Only local labels and numeric measurements may enter container logs.
    {Level, Summary} = summary(Action, Detail, State),
    Time = adapted_navigation_app:event(Level, "Workflow ~p ~p", [Action, Summary]),
    Event = [Time, Action, Detail],
    State#{timeline => [Event | lists:sublist(maps:get(timeline, State, []), 47)]}.

%% Do not pass raw tool input or rejection text into logs.
-spec summary(atom(), term(), map()) -> {atom(), term()}.
summary(drafting, _, State) -> {info, #{coder_attempt => maps:get(attempts, State, 0) + 1}};
summary(tool, _, #{tool_calls := Calls}) -> {info, maps:get(<<"name">>, lists:last(Calls))};
summary(validation, passed, _) -> {info, passed};
summary(validation, Reason, _) when is_atom(Reason) -> {warning, Reason};
summary(installed, Stats, _) -> {notice, Stats};
summary(submitted, Lines, _) -> {info, #{lines => Lines}};
summary(changes, _, _) -> {warning, request_changes};
summary(approved, _, _) -> {notice, approve_candidate};
summary(failed, _, _) -> {error, stopped};
summary(expired, _, _) -> {error, timeout};
summary(rejected, _, _) -> {warning, stopped};
summary(unavailable, _, _) -> {warning, missing_capture};
summary(detected, _, _) -> {info, coordinator};
summary(validating, _, _) -> {info, validator};
summary(reviewing, _, _) -> {info, reviewer};
summary(Action, _, _) -> {info, Action}.

%% Invalidate outstanding permits on any terminal state.
-spec close(atom(), map()) -> map().
close(Phase, Previous) ->
    State =
        case maps:is_key(token, Previous) of
            true when Phase =:= active ->
                entry(installed, maps:with([version, load_us], Previous), Previous);
            true ->
                entry(Phase, maps:get(failure, Previous, null), Previous);
            false ->
                Previous
        end,
    maps:without([preview, approved, turns, token, owner, worker, seen, context], State#{
        gate => closed, phase => Phase
    }).

-doc "End the workflow when the coordinator reports failure.".
-spec handle_cast(term(), map()) -> tuple().
handle_cast(
    {preview, Token, Worker, Source}, #{token := Token, worker := Worker, phase := drafting} = State
) when is_binary(Source), byte_size(Source) =< 16384 ->
    {noreply, State#{preview => Source}};
handle_cast({unchanged, Token}, #{token := Token} = State) ->
    {noreply, close(rejected, State#{failure => <<"Coder returned unchanged source">>})};
handle_cast({coder_error, Token, Reason}, #{token := Token, phase := drafting} = State) ->
    Failure = <<"Coder: ", (atom_to_binary(Reason))/binary>>,
    {noreply, close(failed, State#{failure => Failure})};
handle_cast({review_invalid, Token}, #{token := Token} = State) ->
    {noreply,
        close(failed, State#{failure => <<"Reviewer: missing verdict or incorrect candidate ID">>})};
handle_cast({failed, Token}, #{token := Token} = State) ->
    {noreply, close(failed, State)};
handle_cast(_, State) ->
    {noreply, State}.

-doc "Expire permission on timeout or controller loss.".
-spec handle_info(term(), map()) -> tuple().
handle_info({expire, Token}, #{token := Token} = State) ->
    {noreply, close(expired, State)};
handle_info({'DOWN', _, process, Owner, _}, #{owner := Owner} = State) ->
    {noreply, close(cancelled, State)};
handle_info(_, State) ->
    {noreply, State}.

%% Charge distinct binaries before load and retain the finite budget across process restarts.
-spec reserve_build(integer(), binary()) -> boolean().
reserve_build(1, _) ->
    true;
reserve_build(_, Hash) ->
    Key = {?MODULE, charged},
    Seen = persistent_term:get(Key, #{}),
    MaxBuilds = application:get_env(adapted_navigation, max_builds, 8),
    MaxAtoms = application:get_env(adapted_navigation, max_candidate_atoms, 65536),
    case maps:is_key(Hash, Seen) of
        true ->
            true;
        false when map_size(Seen) < MaxBuilds, (map_size(Seen) + 1) * 16384 =< MaxAtoms ->
            persistent_term:put(Key, Seen#{Hash => true}),
            true;
        false ->
            false
    end.

%% Count admitted sends separately from reported token usage.
-spec increment(atom(), integer(), map(), map()) -> map().
increment(Role, Count, Usage, #{by_role := Totals}) ->
    Before = maps:get(Role, Totals, #{requests => 0, input => 0, output => 0, responses => 0}),
    Reported =
        case map_size(Usage) of
            0 -> 0;
            _ -> 1
        end,
    Totals#{
        Role => #{
            requests => maps:get(requests, Before) + Count,
            responses => maps:get(responses, Before) + Reported,
            input => maps:get(input, Before) + maps:get(<<"input_tokens">>, Usage, 0),
            output => maps:get(output, Before) + maps:get(<<"output_tokens">>, Usage, 0)
        }
    }.
