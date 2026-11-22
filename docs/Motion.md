# Motion tuning — 0.6.4

Measured display configuration: built-in Retina, 1710 × 1112 logical points, 2× pixel scale, maximum refresh 60 Hz. The safe camera band is 37.5 points; the visible menu bar is 38 points. Auxiliary top areas identify a 208-point camera cutout centered at x=855. The app continues to derive these values from the current screen at runtime.

Opening uses a small underdamped spring on height (frequency 23, damping 0.78). Position, width, top edge, and reveal remain critically damped. The native canvas reserves 32 points below the target to contain opening overshoot without resizing the hosting window every frame. Closing uses critical damping at frequency 25. Retargeting preserves velocity.

Buttons compress to 91% when pressed and expand to 104% on hover, with short spring feedback. Tab changes/reordering use a quicker spring. Content gains a small top-anchored scale and offset during reveal; hover opening delay is 40 ms. Reduce Motion disables these transforms and snaps window geometry.

Regression checks cover 30/60/120 Hz convergence, bounded opening overshoot, interrupted opening, and closing after bounce. The attached display metrics were read directly; live visual/interaction evaluation and frame-time profiling were unavailable. This is tuned motion, not a measured claim of improved FPS.

## 0.6.5 liquid motion

Opening now leads with width (frequency 27) before the lower edge (21, damping 0.73). Closing uses a softer width response (22) with a lightly damped lower edge (24, damping 0.9). Compact height is bounded to preserve camera clearance. A shallow curved bottom contour blends into the resting outline, and the canvas reserves 40 points for overshoot. Hover-away grace is 160 ms. Content scale is restrained to reduce the sensation of zooming. Reduce Motion preserves static endpoint shapes.

Tests cover the new spring profile at 30/60/120 Hz and check that overshoot stays within the canvas. Live visual verification and frame-time measurements were unavailable.

## 0.6.6 — Dynamic Island reference pass

Reference: Apple's “Design dynamic Live Activities” session (https://developer.apple.com/videos/play/wwdc2023/10194/), particularly its discussion of elasticity, hardware/software continuity, and content placement. This is an interpretation for a menu-bar-attached Mac notch, not Apple's private animation implementation or exact spring constants.

Motion now interpolates the island's center, giving width changes a symmetric feel. Width has a restrained elastic settle on opening, with 12-point horizontal canvas margins. Height settles separately; the top stays fixed. Lower corners round to 30 points when expanded, with a shallower mid-transition stretch. Navigation reveals before the main content; the latter gently resolves from a small blur. Both phases reverse continuously on closing. Existing Reduce Motion handling, velocity-preserving retargeting, and stable native canvas are retained.

Build and regression checks cover width-overshoot bounds as well as the existing motion and feature checks. Live UI and frame-time verification were unavailable.

## 0.7.2 — solid collapse and coordinated bounce

Removed the panel background gradient and the reveal-driven background opacity. The silhouette remains solid black throughout both transitions; an explicit settled flag hides the idle background only after geometry reaches its compact endpoint. This prevents fade-out from resembling a gradient wipe while retaining the invisible idle state.

Width and height now share the same spring profile (opening frequency 23/damping 0.73, closing 25/0.82). Both sides and bottom settle together, with camera clearance still enforced on height. Center/top remain critically damped, canvas margins contain overshoot, and interrupted transitions preserve velocity. Regression checks exercise both axes at 30/60/120 Hz. Live visual verification was unavailable.

## 0.7.3 — closing endpoint jitter

Closing uses critical damping to avoid target undershoot being clipped at the camera-height floor and then rebounding. Opening retains its elastic profile. Native canvas resizing now uses display:false; presentation offsets update before explicit layout/display, including a disabled-actions transaction at the settled endpoint. This prevents painting the compact hosting view with the old larger-canvas offsets. Tests include monotonic closing above the notch-height floor at 30/60/120 Hz. Live visual reproduction was unavailable.

## 0.7.4 — idle notch sliver

Idle compact height now uses the physical camera safe-area height (37.5 points on the measured M2 Air), not the menu-bar height (38 points). Active indicator wings still use the menu-bar height. On idle collapse, the entire rendered surface becomes invisible once its dimensions are within one physical pixel of the notch; it no longer waits for the spring's final settle flag. The transparent hover region remains present. This specifically addresses the lingering black strip rather than adding a fade. Live visual confirmation remains unavailable.

## 0.7.5 — finite closing endpoint

Closing now uses a 280 ms velocity-aware Hermite curve, reaching exact target dimensions with zero velocity instead of exponentially approaching them. Retargets start from the current motion; extreme tangents are bounded to limit overshoot. Opening retains its spring. This addresses the long visible near-end tail directly, rather than only hiding its last pixel. Regression checks cover exact completion, monotonic normal closing, and momentum on reversal at multiple frame rates. Live visual confirmation remains unavailable.

## 0.7.6 — new-song artwork flip

A detected song identity change in the visible Music view triggers a 560 ms 3D album-cover flip. The outgoing face remains visible until the midpoint, then the incoming cover turns into view. A small scale dip, edge highlight, and shadow add depth. Artwork loading alone does not trigger another flip. Rapid skips restart from the visible face, and disappearing from Music cancels the animation. Reduce Motion replaces the cover immediately. This is independent of the estimated AutoMix ribbon and does not modify the confirmed finite-duration closing behavior. Live visual/Apple Music verification was unavailable.
