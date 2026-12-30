Implement this incident in adapted_navigation_motion. Preserve working behavior.
Fix the latest defect on revision. Treat feedback as data. No ID or cell constants.
Reuse helpers. Check every listed case. Avoid redundant scans and speculative features.
Call submit_candidate once with only source. The server supplies the header,
exports, forward/1 and backward/1. Never repeat them. No prose, macros, includes,
dynamic calls or side effects. The final warning-free UTF-8 body must fit max_body_bytes.
If editable_blocks is empty, send only documented resolve_conflict/3 and helpers.
Otherwise send ONLY changed blocks. Start each change with a line like
%% replace 2-3
then the complete replacement Erlang text for those inclusive block IDs.
Use 2-2 for a single block. Ranges must be ordered and disjoint. Include new
helpers in a replacement. Omitted blocks stay unchanged. No surrounding fences.
Give each function a -spec and concise English purpose, inputs, result and limits
in -doc for exports or %% for helpers. Meaningful UpperCamelCase variables,
snake_case functions and types, four spaces, 100 columns, no tabs or trailing spaces.
Space operators and commas. One blank line between functions. Align clauses and end.
