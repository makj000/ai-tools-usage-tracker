# 2026-12-04 — Avatar slot bars, optional faces, thicker weekly bars

## Requests and decisions
- Kejia asked for usage bars inside each menu-bar avatar slot, and then for the horizontal bars to be thicker and use more of the vertical space ("the horizontal bars need to be thicker too, and you can take more vertical space I think").
- Faces are optional and hidden by default (Show Faces / Hide Faces button in the hover popover).

## Result
- Avatar slot, left to right: two vertical 5h bars (5h used in the agent's tint, orange/red on alerts; 5h time elapsed at 45% alpha), the optional face, then the mood prop.
- The mood prop is lifted (`propRowShift`, ending on grid row 10) so two 3pt weekly bars (weekly used, week time elapsed) fit at the bottom of the full-height card.
- Avatar cards no longer draw colored side borders; bars-only mode keeps them.
- New hover-layout test covers the slot layout. `npm test`: all passed. Menu bar app rebuilt and running since 00:56 (v3.129.0); committed as v3.130.0.

## Open
- Menu-bar cards look faded on inactive displays because macOS dims the whole menu bar. Kejia chose System Settings → Accessibility → Display → Reduce transparency (option 2c); not yet confirmed that it removes the dimming.
