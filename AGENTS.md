# Repository guidance

- Read `CONTRIBUTING.md` before changing code or release configuration. Keep changes focused on the request and preserve unrelated work.
- Preserve the addon's supported WoW Forever and Classic Era client and Lua compatibility. Guard unavailable client APIs, keep saved data compatible, and avoid new runtime dependencies unless clearly justified.
- Maintain accurate `## Interface:` headers across supported clients (e.g. `16001` for Forever, active `1.15.x` interface numbers such as `11509, 11508, ...` for Classic Era) in both base and flavor-specific TOC files to prevent "out of date" warnings on live patches.
- Follow existing code style and native WoW UI conventions. Keep tooltips compact and routine addon behavior quiet.
- Review addon UI changes against each affected approved Figma state linked in `docs/UI_IMPLEMENTATION.md`. Identify which states were visually checked and whether the check used a live client or WoWLua.
- Keep `README.md` focused on installing, configuring, and using the addon. Put contributor and release procedures in `CONTRIBUTING.md`; keep agent instructions here. Public addon documentation should contain no conversation history, agent commentary, or internal workflow notes.
- Keep documentation accurate to implemented behavior. Record user-facing addon changes under `Unreleased` in `CHANGELOG.md`; do not rewrite published release history or add routine repository housekeeping to the changelog.
- For code changes, run the test runner `python3 tests/run_tests.py` and smoke tests. Report what was verified and any checks that could not run; do not claim in-game testing without performing it.
- Keep the pull-request checks running the Python suite, Lua 5.1 smoke tests, and locked WoWLua check, test, and build. Keep the CI WoWLua version aligned with `wowlua.json`.
- Commit continuously as coherent units of work are completed and relevant checks pass; do not leave all completed work for one final commit. Review the staged diff before each commit and use focused commits with clear messages. Push only when requested or already authorized; do not overwrite unrelated changes or rewrite shared history.
- Update documentation alongside implementation in the same commit: player usage and limitations in `README.md`, contributor/data-refresh/release procedures in `CONTRIBUTING.md`, and agent guidance here. Record user-facing changes under `Unreleased` in `CHANGELOG.md`; keep housekeeping out of the changelog.
- Treat Forever and Classic Era data as separate sources of truth. Never present Classic vendor inventories, locations, faction access, or prices as verified Forever facts. Keep source attribution, observation dates, and reproducible refresh inputs with generated data. Stage the Forever snapshot and Lua before replacing either. Preserve the last validated pair on failure and retain the recovery copy if rollback is blocked.
- Change versions, create tags, or publish releases only when requested. Follow the release procedure and verify the installable ZIP layout when changing packaging. Exclude tests, contributor docs, and agent instructions from addon packages.
- Keep credentials and tokens out of repository files, logs, and public documentation.
- Specify UTF-8 for text file I/O in data tools and use UTF-8 for Lua contribution JSON exchanged with Python.

- Display fresh local vendor prices directly across characters. Prefer a usable current-character price, then a fresh price from another character that matches any known cost type. Keep purchase access and discount-based cheapest badges character-specific, and never infer a base price from an unknown discount.
- Keep learned and corroborated Forever inventories discoverable regardless of age. Apply freshness to price, stock, purchase access, and waypoint evidence independently. Source omissions alone never remove a confirmed seller.
- Merge overlapping Forever sellers without letting bundled inventory dates hide fresh local prices or incomplete scans erase usable coordinates. Preserve the original date of any location carried across visits.

- After addon changes pass relevant checks, copy the updated addon files to `E:/World of Warcraft/_forever_/Interface/AddOns/VendorItemCheck` and verify the copied contents.
