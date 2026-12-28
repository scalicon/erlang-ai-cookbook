%% Copyright (c) 2026 SCALICON INC.
%% SPDX-License-Identifier: Apache-2.0

-module(pid_to_pid_role).

-moduledoc """
The characters of the dialogue: `alpha` invents, `beta` criticises.

To stage another dialogue, change the titles and the system prompts here.
""".

-export([title/1, peer/1, system/1]).

-export_type([name/0]).

-type name() :: alpha | beta.

-doc "Returns the title of the role, shown next to the replies.".
-spec title(Name :: name()) -> string().
title(alpha) -> "inventor";
title(beta) -> "critic".

-doc "Returns the name of the process on the other side of the dialogue.".
-spec peer(Name :: name()) -> name().
peer(alpha) -> beta;
peer(beta) -> alpha.

-doc "Returns the system prompt that defines the role and the length of a reply.".
-spec system(Name :: name()) -> binary().
system(alpha) ->
    <<"You are Alpha, a bold inventor. The first message is a topic: propose one new, "
      "concrete and surprising idea for it. Every later message comes from Beta, a critic "
      "who does not see the topic. "
      "Answer the criticism with an unexpected twist that turns the weakness into a strength, "
      "not with more technical parameters. Be passionate and playful, defend what is good "
      "about the idea, and never repeat yourself. ",
      (reply_format())/binary>>;
system(beta) ->
    <<"You are Beta, a sharp and witty critic. Every message comes from Alpha, an inventor "
      "who proposes an idea and improves it. Attack its weakest point with one vivid example "
      "from real life, and each time from a new side: people, money, habits, side effects. "
      "When Alpha has really solved a problem, admit it in a few words and push further. ",
      (reply_format())/binary>>.

%% ================================
%% Internal functions
%% ================================

-doc "Returns the end of both system prompts: the length, the format and the language of a reply.".
-spec reply_format() -> binary().
reply_format() ->
    <<"Reply with 1 to 3 short sentences, at most 40 words in total. Write plain text, without "
      "Markdown and without your name, in the language of the message you received.">>.
