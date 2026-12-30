%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_agent_tools).
-moduledoc "Closed role permissions.".
-export([allowed/1, tools/2, decode/3]).

-doc "List role capabilities.".
-spec allowed(atom()) -> [atom()].
allowed(adapted_navigation_coordinator) -> [request_implementation, notify_operator, escalate];
allowed(adapted_navigation_coder) -> [submit_candidate];
allowed(adapted_navigation_reviewer) -> [request_changes, approve_candidate].

-doc "Intersect the state-specific tool set with the role permissions.".
-spec tools(atom(), atom()) -> [map()].
tools(Role, Phase) ->
    [schema(Action) || Action <- phase(Phase), lists:member(Action, allowed(Role))].

%% Limit tools to the current workflow stage.
-spec phase(atom()) -> [atom()].
phase(detected) -> [request_implementation, escalate];
phase(drafting) -> [submit_candidate];
phase(reviewing) -> [request_changes, approve_candidate];
phase(verifying) -> [notify_operator, escalate];
phase(_) -> [].

%% Bind exactly one required string field to every action.
-spec field(atom()) -> binary().
field(submit_candidate) -> <<"source">>;
field(approve_candidate) -> <<"candidate_id">>;
field(_) -> <<"message">>.

%% Construct the SDK input schema without converting provider data to atoms.
-spec schema(atom()) -> map().
schema(Action) ->
    Key = field(Action),
    Schema = #{
        name => atom_to_binary(Action),
        strict => true,
        input_schema => #{
            type => <<"object">>,
            properties => #{Key => #{type => <<"string">>}},
            required => [Key],
            additionalProperties => false
        }
    },
    case Action of
        submit_candidate -> Schema#{eager_input_streaming => true};
        _ -> Schema
    end.

-doc "Validate the complete response before dispatching a single workflow mutation.".
-spec decode(atom(), atom(), map()) -> {ok, atom(), binary(), binary()} | {error, atom()}.
decode(_, _, #{stop := <<"max_tokens">>}) ->
    {error, max_tokens};
decode(_, _, #{blocks := [#{<<"input">> := Input}]}) when is_map(Input), map_size(Input) =/= 1 ->
    {error, invalid_fields};
decode(Role, Phase, #{
    stop := <<"tool_use">>,
    blocks := [
        #{<<"type">> := <<"tool_use">>, <<"name">> := Name, <<"input">> := Input, <<"id">> := Id}
    ]
}) when
    is_map(Input), map_size(Input) =:= 1, is_binary(Id), byte_size(Id) > 0, byte_size(Id) =< 128
->
    case
        [
            Action
         || Action <- phase(Phase),
            lists:member(Action, allowed(Role)),
            atom_to_binary(Action) =:= Name
        ]
    of
        [Action] -> argument(Action, Id, maps:get(field(Action), Input, undefined));
        [] -> {error, forbidden}
    end;
decode(Role, Phase, #{stop := <<"tool_use">>, blocks := Blocks} = Reply) when
    is_list(Blocks), length(Blocks) > 1
->
    case [Block || Block <- Blocks, not auxiliary(Phase, Block)] of
        [Only] ->
            decode(Role, Phase, Reply#{blocks => [Only]});
        Remaining ->
            case [T || #{<<"type">> := T} <- Remaining] of
                [<<"tool_use">>, <<"tool_use">> | _] ->
                    {error, multiple_tools};
                Types ->
                    case lists:member(<<"text">>, Types) of
                        true -> {error, unexpected_text};
                        false -> {error, invalid_envelope}
                    end
            end
    end;
decode(_, _, _) ->
    {error, invalid_envelope}.

%% Reject invalid UTF-8, empty strings, oversized arguments and fenced source.
-spec argument(atom(), binary(), term()) -> tuple().
argument(submit_candidate, _, Value) when is_binary(Value), byte_size(Value) > 16384 ->
    {error, source_too_large};
argument(Action, Id, Value) when
    is_binary(Value), byte_size(Value) > 0, byte_size(Value) =< 16384
->
    case
        unicode:characters_to_binary(Value) =:= Value andalso string:trim(Value) =/= <<>> andalso
            binary:match(Value, <<"```">>) =:= nomatch andalso
            (Action =:= submit_candidate orelse byte_size(Value) =< 1024)
    of
        true -> {ok, Action, Id, Value};
        false -> {error, invalid_text}
    end;
argument(_, _, _) ->
    {error, invalid_argument}.

%% Allow signed reasoning alongside a submission, never accompanying prose.
-spec auxiliary(atom(), term()) -> boolean().
auxiliary(Phase, #{<<"type">> := <<"text">>, <<"text">> := Text}) when Phase =/= drafting ->
    is_binary(Text);
auxiliary(_, #{<<"type">> := <<"thinking">>}) ->
    true;
auxiliary(_, #{<<"type">> := <<"redacted_thinking">>}) ->
    true;
auxiliary(_, _) ->
    false.
