Self-heal: preserve v2. With [6,2] blocked, use any safe route to pass.
Finish on row 3 in reversed order. Separate corridor test: only [1,1] through [11,1] and
pocket [3,0] are open. Start [5,1] and [7,1], goals [10,1] and [2,1]
respectively. Finish both within 24 ticks. Also reflect all cells about x=6.
Also resolve a single blocked traveler when its partner has goals=[].
That partner is parked. It may yield or retreat temporarily but must return
to its original pos in the same synchronized plan. End with the traveler at
its goal within 24 ticks. Test the same corridor with pocket [3,0], parked
[10,1], traveler [11,1] targeting [2,1], and its reflection about x=6.
When sealed, hold or escalate. Do not rely on participant order or IDs.
