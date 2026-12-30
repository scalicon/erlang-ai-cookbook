%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(adapted_navigation_motion).
-moduledoc "Baseline route primitives.".
-export([forward/1, backward/1]).

-doc "Take the next cell on a nonempty route.".
-spec forward([[integer()]]) -> [integer()].
forward([Next | _Rest]) ->
    Next.

-doc "Take the previous cell from newest-first history.".
-spec backward([[integer()]]) -> [integer()].
backward([Previous | _Rest]) ->
    Previous.
