%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_replay).
-moduledoc "Read verified, locally captured tool turns outside the release.".
-export([load/2, next/3]).

-doc "Verify capture provenance and the current base before use.".
-spec load(learn | self_heal, binary()) -> {ok, list()} | unavailable.
load(Chapter, Base) ->
    try
        Root = "/app/test/fixtures/replay",
        {ok, Data} = file:read_file(filename:join(Root, "manifest.json")),
        Name = atom_to_binary(Chapter),
        #{
            <<"origin">> := <<"live_capture">>,
            <<"model">> := Model,
            <<"chapters">> := #{Name := Entry}
        } = json:decode(Data),
        true = is_binary(Model) andalso byte_size(Model) > 0,
        #{<<"base_sha256">> := Expected, <<"turns_sha256">> := Digest} = Entry,
        Expected = binary:encode_hex(crypto:hash(sha256, Base)),
        Folder = filename:join(Root, atom_to_list(Chapter)),
        Turns = json:decode(verified(filename:join(Folder, "turns.json"), Digest)),
        true = is_list(Turns) andalso length(Turns) > 0 andalso length(Turns) =< 5,
        {ok, [source(Folder, Turn) || Turn <- Turns]}
    catch
        _:_ -> unavailable
    end.

%% Read only the fixed data files with matching SHA-256.
-spec verified(string(), binary()) -> binary().
verified(Path, Expected) ->
    {ok, Bytes} = file:read_file(Path),
    Expected = binary:encode_hex(crypto:hash(sha256, Bytes)),
    Bytes.

%% Substitute original source bytes without rewriting the candidate.
-spec source(string(), map()) -> map().
source(
    Folder,
    #{
        <<"attempt">> := Number,
        <<"source_sha256">> := Digest,
        <<"block">> := #{<<"name">> := <<"submit_candidate">>} = Block
    } = Turn
) when
    Number >= 1, Number =< 3, is_integer(Number)
->
    Path = filename:join([
        Folder, "0" ++ integer_to_list(Number), "adapted_navigation_motion.erl.txt"
    ]),
    Turn#{<<"block">> => Block#{<<"input">> => #{<<"source">> => verified(Path, Digest)}}};
source(_, #{<<"block">> := #{<<"name">> := <<"submit_candidate">>}}) ->
    error(missing_source);
source(_, Turn) ->
    Turn.

-doc "Match the next recorded turn to the current role and phase.".
-spec next(atom(), atom(), list()) -> {ok, map(), list()} | unavailable.
next(Role, Phase, [
    #{
        <<"role">> := RecordedRole,
        <<"phase">> := RecordedPhase,
        <<"block">> := Block,
        <<"stop_reason">> := Stop
    }
    | Rest
]) ->
    case {atom_to_binary(Role), atom_to_binary(Phase)} of
        {RecordedRole, RecordedPhase} -> {ok, #{stop => Stop, blocks => [Block]}, Rest};
        _ -> unavailable
    end;
next(_, _, _) ->
    unavailable.
