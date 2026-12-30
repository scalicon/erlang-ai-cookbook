%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_app).
-moduledoc "Cowboy and application lifecycle.".
-behaviour(application).
-include_lib("kernel/include/logger.hrl").
-export([start/2, stop/1, event/3, utc/1]).

-doc "Record a safe application event and return its exact WebSocket timestamp.".
-spec event(logger:level(), string(), list()) -> integer().
event(Level, Format, Args) ->
    Time = erlang:system_time(millisecond),
    Meta = #{time => Time * 1000},
    case Level of
        debug -> ?LOG_DEBUG(Format, Args, Meta);
        info -> ?LOG_INFO(Format, Args, Meta);
        notice -> ?LOG_NOTICE(Format, Args, Meta);
        warning -> ?LOG_WARNING(Format, Args, Meta);
        error -> ?LOG_ERROR(Format, Args, Meta)
    end,
    Time.

-doc "Serialize server time for private run artifacts.".
-spec utc(integer()) -> binary().
utc(Time) ->
    list_to_binary(calendar:system_time_to_rfc3339(Time, [{unit, millisecond}, {offset, "Z"}])).

-doc "Start the supervision tree and HTTP routes.".
-spec start(term(), term()) -> {ok, pid()}.
start(_, _) ->
    Level =
        case os:getenv("NAV_LOG_LEVEL") of
            "debug" -> debug;
            _ -> info
        end,
    ok = logger:set_module_level(?MODULE, Level),
    ok = logger:update_formatter_config(default, #{
        time_offset => "Z", single_line => true, template => [time, " [", level, "] ", msg, "\n"]
    }),
    event(info, "Adapted Navigation starting provider=~s", [os:getenv("MODE", "offline")]),
    {module, adapted_navigation_motion} = code:ensure_loaded(adapted_navigation_motion),
    {ok, Baseline} = file:read_file("/app/src/adapted_navigation_motion.erl"),
    {ok, _} = adapted_navigation_validator:validate(Baseline, baseline),
    case {os:getenv("MODE"), code:is_loaded(adapted_navigation_replay)} of
        {"replay", false} ->
            Path = filename:join([os:getenv("RUN"), "build", "support", "adapted_navigation_replay"]),
            {module, adapted_navigation_replay} = code:load_abs(Path);
        _ ->
            ok
    end,
    {ok, Root} = adapted_navigation_sup:start_link(),
    Routes = cowboy_router:compile([
        {'_', [
            {"/ws", adapted_navigation_ws_handler, []},
            {"/", cowboy_static, {priv_file, adapted_navigation, "www/index.html"}},
            {"/[...]", cowboy_static, {priv_dir, adapted_navigation, "www"}}
        ]}
    ]),
    Socket =
        case os:getenv("ADAPTED_NAVIGATION_TEST_LISTENER") of
            "loopback" -> [{ip, {127, 0, 0, 1}}, {port, 18080}];
            _ -> [{port, 8080}]
        end,
    {ok, _} = cowboy:start_clear(adapted_navigation_http, Socket, #{
        env => #{dispatch => Routes}
    }),
    event(info, "HTTP listener ready port=~p", [proplists:get_value(port, Socket)]),
    {ok, Root}.

-doc "Release the listener.".
-spec stop(term()) -> ok.
stop(_) ->
    cowboy:stop_listener(adapted_navigation_http).
