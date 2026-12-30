%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_ws_handler).
-moduledoc "Loopback WebSocket controls.".
-behaviour(cowboy_websocket).
-export([init/2, websocket_init/1, websocket_handle/2, websocket_info/2]).

-doc "Require the browser origin to match a local host.".
-spec init(map(), term()) -> tuple().
init(Request, _) ->
    Host = cowboy_req:host(Request),
    Origin = cowboy_req:header(<<"origin">>, Request),
    Expected = iolist_to_binary(cowboy_req:uri(Request, #{path => undefined, qs => undefined})),
    case lists:member(Host, [<<"localhost">>, <<"127.0.0.1">>]) andalso Origin =:= Expected of
        true -> {cowboy_websocket, Request, undefined, #{max_frame_size => 8192}};
        false -> {ok, cowboy_req:reply(403, Request), undefined}
    end.

-doc "Send an initial snapshot.".
-spec websocket_init(term()) -> tuple().
websocket_init(_) ->
    Connected = adapted_navigation_app:event(info, "WebSocket connected", []),
    erlang:send_after(2000, self(), heartbeat),
    websocket_info(refresh, #{connected_at => Connected}).

-doc "Validate JSON before dispatch.".
-spec websocket_handle(term(), term()) -> tuple().
websocket_handle({text, Bytes}, State) ->
    try json:decode(Bytes) of
        Command when is_map(Command) ->
            Reply = gen_server:call(adapted_navigation_simulation, Command),
            Type =
                case Reply of
                    accepted -> 'command.accepted';
                    _ -> 'command.rejected'
                end,
            World = gen_server:call(adapted_navigation_simulation, snapshot),
            Answer = (maps:with([epoch, map_revision, tick], World))#{
                type => Type,
                result => Reply,
                request_id => maps:get(<<"request_id">>, Command, null)
            },
            {[{text, json:encode(Answer)}], State};
        _ ->
            {[{close, 1007, <<"Expected object">>}], State}
    catch
        error:_ -> {[{close, 1007, <<"Invalid JSON">>}], State}
    end;
websocket_handle(_, State) ->
    {[], State}.

-doc "Coalesce unchanged snapshots.".
-spec websocket_info(term(), term()) -> tuple().
websocket_info(heartbeat, State) ->
    erlang:send_after(2000, self(), heartbeat),
    {[{ping, <<>>}, {text, json:encode(#{type => heartbeat})}], State};
websocket_info(refresh, Previous) ->
    erlang:send_after(75, self(), refresh),
    World = gen_server:call(adapted_navigation_simulation, snapshot),
    Status = gen_server:call(adapted_navigation_code_manager, console),
    Current = World#{policy => Status},
    case Current =:= Previous of
        true ->
            {[], Previous};
        false ->
            Source =
                case Previous of
                    #{policy := #{digest := Digest}} when Digest =:= map_get(digest, Status) -> [];
                    _ ->
                        Text = gen_server:call(adapted_navigation_code_manager, source),
                        [{text, json:encode(#{type => source, source => Text})}]
                end,
            Snapshot =
                case Previous of
                    #{connected_at := Time} ->
                        Sent = adapted_navigation_app:event(info, "Initial snapshot ready", []),
                        Current#{connected_at => Time, snapshot_at => Sent};
                    _ ->
                        Current
                end,
            %% Resend the bounded tool history on changes and reconnects only.
            Payload =
                case Previous of
                    #{policy := #{tool_calls := Calls}} when
                        Calls =:= map_get(tool_calls, Status)
                    ->
                        Snapshot#{policy => maps:remove(tool_calls, Status)};
                    _ ->
                        Snapshot
                end,
            {[{text, json:encode(Payload)} | Source], Current}
    end;
websocket_info(_, State) ->
    {[], State}.
