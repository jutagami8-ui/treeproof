
- No cross-contract calls or traits
- Single contract, clean and simple
- Focus: auditable registry for planted trees with verification workflow

## Core Concepts

- Plots: A plot represents a location and species for planting, registered by a plot owner.
- Claims: A planter submits a claim for trees planted on a plot with supporting media hash.
- Verification: Approved verifiers attach satellite-derived proof hashes to validate or reject claims.
- Species: Admin-curated species registry to standardize entries.
- Stats: Per-user and global counters for transparency.

## Roles

- Contract Owner (admin): Manages verifiers, species, and ownership transfer.
- Verifier: Authorized to verify or reject claims and attach satellite proof hashes.
- Planter/Plot Owner: Registers plots and submits claims.

## Data Stored On-Chain

- Maps: verifiers, species, plots, claims, user-stats, plot-stats
- Vars: contract-owner, next IDs (plot, claim, species), global stats

## Workflow

1) Admin adds valid species entries; optionally enables/disables species.
2) Plot owner registers a plot with a geohash-like string, area, species, and metadata URI.
3) Planter submits a claim for trees planted on a registered plot including an image proof hash.
4) Verifier attaches a satellite proof hash and marks the claim verified or rejected.
5) Global and per-user stats update accordingly.

## Build and Check

Requirements: Clarinet installed.

- Check contract syntax
  - npm run check
  - or: clarinet check

- Lint TypeScript tests (if you add any):
  - npm run test

## Repository Structure

- Clarinet.toml, settings/: Clarinet configuration
- contracts/: Clarity contracts (.clar)
- tests/: Test scaffolding
- docs/: PR and commit message templates
- README.md: This file

## Security Notes

- Only contract owner can manage verifiers and species.
- Only plot owner can update their plot.
- Verifiers cannot self-assign; must be granted by admin.
- Claims are immutable except by verification updates.

## Limitations

- No tokens or rewards; pure registry and verification logic
- No cross-contract calls or traits
- Satellite verification is represented as a content hash only; off-chain process is out of scope

## License

MIT