# To do

## Trips follow-ups (from the 2026-12-01 prompt audit)

- [ ] **Generate seasonal research drafts.** Set `ANTHROPIC_API_KEY`, then run `scripts/research-seasonality/research.py` (see its `README.md`) for the destinations in `destinations.txt`. No drafts exist yet.
- [ ] **Review and approve seasonal entries.** Read each draft with `review.py <id>`, then `review.py --approve <id> --reviewer "<name>"`. `data/seasonality/approved.json` is still empty, so no seasonal prices ship until this is done. Rebuild with `scripts/build-cost-data.py` afterwards.
- [ ] **Decide where `docs/` lives.** Commit `660bd61` stopped tracking `docs/`, so the Trips prompts and the design docs (`group-trips-sync.md`, `estimate-calibration.md`) exist only locally. Re-track them or back them up.
- [x] **Fix `scripts/test.sh` simulator auto-pick.** With no `DESTINATION`, it picked an iPhone 18 Pro Max on iOS 27, whose runtime isn't installed, and failed. It now skips ineligible destinations and only picks an iOS version with an installed runtime. The first-launch check is now only a hint when no simulator is found, since it also failed on Macs whose simulators work.
- [ ] **Verify trip sharing between two simulators.** Share from one, open the link on the other with `xcrun simctl openurl <device> "monetic://trip?d=…"`, and confirm the join and "Update plan" flows.
- [ ] **Try the AI trip entry on an Apple Intelligence device or simulator.** Type a trip sentence and confirm the form fills. Run `scripts/eval-trip-intent/run.sh` there to get an accuracy score.
