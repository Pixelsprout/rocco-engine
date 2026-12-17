# 0064: A shadow cascade picks its own tier, and an impostor never casts

Status: accepted, 2026-12-16. Grilled for the Forest at distance map
(xh811y3s), ticket v8rfrzai. Builds on: ADR 0058, ADR 0060, ADR 0061,
ADR 0063. Amends: ADR 0058, ADR 0061 and ADR 0063, for the tier that a
Shadow pass draws. Settles the open `casts_shadow` of ADR 0060.

## Context

ADR 0058 made each Shadow pass draw the tier that the Camera distance
picks. That has three problems for a Scatter (ADR 0063):

- A group that straddles a tier is picked per point and culled by the
  Camera frustum. Trees outside the view, but inside a cascade, lose
  their shadows.
- The shadow switches hard at the middle of a fade band (ADR 0061), so
  it pops while the Camera moves.
- A cascade cannot draw a straddling group from its persistent range.

The impostor tier (ADR 0060) has no shadow program. The research note
(branch `research/forest-lod-impostors`) found that Horizon Zero Dawn
picks a fixed shadow LOD per cascade and lets the cascade blend hide the
change. It also found that light-facing impostor casters need bias and
offset tricks to look right.

`Scene.shadow.distance` defaults to 150 m with more than one cascade, at
most 4 cascades. The last cascade fades to no shadow.

## Decision

- **Pick per cascade.** Each cascade picks a tier for each LOD set Draw
  and each Scatter group. It uses the ADR 0058 scaled distance, with the
  cascade's slice-near distance in place of the box distance. A Draw uses
  its largest scale axis. A Scatter group uses its largest point scale.
  The rule is the same for `Placed` Draws and Scatter groups.
- The tier changes only at a cascade edge, where `CASCADE_BLEND` already
  cross-fades the cascades. The Shadow passes do not dither, and the hard
  switch at the band middle (ADR 0061) is gone.
- **Scatter shadows.** Each cascade picks the tier for each Scatter group.
  It culls subranges of that group against the light box. Each subrange
  holds points from one cell up to 16 m across. It draws from the
  persistent buffer and can cast outside the Camera view.
- **No impostor caster.** An impostor never casts. When a cascade's pick
  lands on an impostor tier, the cascade draws the closest loaded mesh
  tier finer than the impostor. If no such tier is loaded, that Draw or
  group casts nothing. A cascade never falls back to an impostor.
- **Impostor receives.** An impostor receives shadows at the world
  position of its atlas depth, the same position its depth write uses,
  with today's normal bias.
- **Measure.** The Frame stats (ADR 0063) add casters per cascade by
  tier, as points and as triangles. The spec's gate runs with the
  example's shadow settings. A second run with shadows off gives the
  shadow share of the Frame. There is no separate shadow budget.

## Considered options

- Keep the Camera pick and add a per-cascade cull to the per-point path.
  Rejected: the shadow still pops at the band middle, and every cascade
  depends on the transient buffer.
- A fixed tier index per cascade, written in the LOD set. Rejected: it adds
  an authored field, and the slice-near pick gets the same result from
  the `until` values the set already has.
- A depth-only impostor program, a quad that faces the Sun and samples the
  atlas frame nearest the light. Rejected for now: it is a new Prelude
  variant, and shipped engines add bias or offset meshes to hide its
  artifacts. A few thousand reduced-mesh casters inside 150 m cost less
  work to build.
- No shadow at all from trees at impostor distance. Rejected: a game that
  sets a shadow distance past the impostor's first distance would show a
  ring of trees with no shadow.

## Consequences

- A tree's shadow tier and its visible tier can differ. Cascade 0 picks
  the finest tier, so they differ only where the shadow texels are coarse.
- The instanced Shadow passes batch by the cascade's tier, so a Draw can
  submit a different mesh per cascade.
- The reduced mesh casts out to the shadow distance. The cost grows with
  the cascade count and the distance, which the tier budget sets.
- The reduced-mesh shadow falls on the impostor surface, which can show
  acne. A screenshot check in the spec's tickets looks for it. If acne
  shows, the impostor programs get a larger bias, not a new mode.
