%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(llm_client).

-moduledoc """
The only place that calls the Anthropic SDK.

The SDK itself reads `ANTHROPIC_API_KEY`; if the key is missing,
`anthropic_client:new/1` returns `{error, Binary}` and the step fails with a
clear error. The model, `max_tokens`, `recv_timeout` and `cacertfile` come
from the `shell_multiagents` application environment.
""".

-export([chat/2]).

-doc "Sends one user message with the given system prompt and returns the answer text.".
-spec chat(System :: binary(), Prompt :: iodata()) -> {ok, binary()} | {error, term()}.
chat(System, Prompt) ->
    Options = #{recv_timeout => env(recv_timeout), cacertfile => env(cacertfile)},
    request(anthropic_client:new(Options), System, Prompt).

request({ok, Client}, System, Prompt) ->
    try
        result(
            anthropic_client_messages:create(Client, #{
                model => env(model),
                max_tokens => env(max_tokens),
                system => System,
                messages => [#{role => <<"user">>, content => iolist_to_binary(Prompt)}]
            })
        )
    after
        anthropic_client:close(Client)
    end;
request({error, _} = Error, _, _) ->
    Error.

result({ok, #{<<"content">> := Content}}) ->
    {ok, iolist_to_binary([Text || #{<<"type">> := <<"text">>, <<"text">> := Text} <- Content])};
result({ok, Other}) ->
    {error, {unexpected_response, Other}};
%% Drop response headers: only the status and error body are logged (429, 401, ...).
result({error, {http_error, #{status := Status, body := Body}}}) ->
    {error, {http_error, Status, Body}};
result({error, _} = Error) ->
    Error.

env(Key) ->
    {ok, Value} = application:get_env(shell_multiagents, Key),
    Value.
