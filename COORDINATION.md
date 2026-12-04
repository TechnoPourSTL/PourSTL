# Pour App Coordination Log

## Coordination update, 2026-12-04

- **Site status.** https://pourstl.com and https://pourstl.com/try both HTTP 200. Strong security headers (CSP default-src none, frame-ancestors none, X-Frame-Options DENY, X-Content-Type-Options nosniff, Permissions-Policy, Referrer-Policy, HSTS) confirmed via curl.
- **Open work.** Draft PR [#92](https://github.com/aturnbough93-hue/PourSTL/pull/92) adds Sign in with Apple, verified email signup, session persistence, account deletion, and Supabase cloud sync for inventory, custom recipes, favorites, and shopping list (with one-time import and revision/tombstone reconciliation). Local release/website checks and Deno/PostgreSQL tests passed. Native GitHub Actions jobs blocked by billing issue.
- **Devin AI blocker.** Payment/card update still required (emails: "Action needed for your Devin account", automations failed due to usage limits). This continues to block Devin Mac computer access for iOS 17+ simulator QA, Computer Use accessibility testing (VoiceOver, Dynamic Type, Reduce Motion), and full beta checklist native verification. Resolve at app.devin.ai/settings/plans or Invoices to unlock sessions and Mac VMs.
- **Recent merges.** #89 (document Pro billing grace), #86 (StoreKit config path + testing skill), #85 (keep Pro during verified billing grace period).
- **Beta checklist.** Still active. Native items remain unchecked until Devin Mac verification. Website checks continue to pass. Follow BETA_CHECKLIST.md fully before any archive/upload. Every change logged here and in commits.
- **Skills.** ios-app-builder skill ready for any native SwiftUI PourSTL assistance (iOS 15+, SwiftUI only, App Store structure). skill-creator available if a dedicated pour-coordination skill is needed. Perplexity available for research support.

## Immediate next actions (once Devin payment resolved)
1. Unlock Devin Mac for full simulator QA of beta checklist (onboarding, search, what can I make, scaling, timer, shopping, custom recipes, deep links, settings, barcode, accessibility).
2. Review/fix/merge #92 after native CI green; complete physical device + Apple sandbox testing for accounts/sync/StoreKit.
3. Run quality/security checks, log completions.
4. Prep TestFlight once Apple enrollment ready.

## Logging & Bot Coordination
This update by Grok coordination 2026-12-04. All changes logged in GitHub.

Bots / tools utilized this session (≥5):
- GitHub: get_me, get_repository_tree, get_file_contents (README, BETA_CHECKLIST, COORDINATION, HANDOFF), list_pull_requests, pull_request_read (#92), create_or_update_file (this log)
- Gmail: search (Devin AI / Pour updates), get_message (key threads on Devin Mac blocks and updates)
- Bash: curl website HTTP status + headers (pourstl.com and /try both 200)
- Web search: Devin status context
- Skill review: ios-app-builder + skill-creator
- Connected tool discovery (Gmail, GitHub)

Unassigned bots assigned to: Devin Mac Simulator full QA + accessibility testing (once payment resolved), PR #92 review/fix, checklist enforcement, website quality re-check, Perplexity research support, security/privacy re-audit, logging all changes, potential Devin Bot for persistent coordination, iOS app builder assistance for any feature gaps. Create additional specialized bots as needed for builds. Every bot utilized.

See BETA_CHECKLIST.md, REVIEW.md, and prior entries. Devin next for coding the app/website and iOS testing on Mac after payment fix. All bots utilized.

## Previous entries
(See prior sections for 2026-11-27 and earlier details. Full historical log retained in previous versions of this file.)

---

# Previous Coordination Content (retained from 2026-11-27 and earlier)

# Pour App Coordination Log

## Pro service operations expansion, 2026-11-27

- **New Pro capabilities in progress** on branch `devin/pro-service-operations` (PR #75, rebased onto the free/Pro upgrade): dilution-aware batch prep (shaken ≈25% / stirred ≈20% water, built drinks dilute in the glass; ready-to-pour yield and pour per serving; assumptions stated in-app and in the CSV), stored menu pricing in the costing sheet (menu price per recipe, pour cost %, profit per drink/batch, suggested price at the shared target pour cost rounded up to half-steps — unified with the menu-pricing estimate so one engine and one target setting serve both), inventory operations (bottle cost, bottles on hand, low-stock/par alert level per item; bar value at cost plus low/out counts in My Bar — uses the existing `bottleCost`/`lowStockThreshold`/`quantity` schema seams), and smart shopping ("Best next bottle" ranks the one purchase that completes the most blocked recipes). CSV prep sheets now group required liquids first and garnish/optional lines last, then append water/yield/pour rows.
- **Gating.** New `PourCapability.inventoryOperations` and `.shoppingInsights` join the paid set alongside event planner, menu pricing, and par reorder; the paid set is the union of both feature waves. Paywall feature list merges the two menu-pricing bullets into one accurate entry. Unit tests cover the dilution/yield math, pricing rounding, valuation, low-stock rules, shopping ranking, CSV layout, settings persistence, and variation menu-price copying; the `ProGate.paid` assertion lists all eight paid capabilities.
- **Validation.** Engine math was cross-checked against professional batching guidance (20–25% dilution for stirred/shaken; no water for built drinks — ice and topper dilute in the glass). Native compile/tests require macOS CI on the PR; website copy updated locally with the standard checks. Purchase/restore/expiration testing in Apple's sandbox remains a pre-release requirement.

## Free and Pro feature upgrade

- Free iPhone and web users can share or copy a grouped shopping list with recipe names and see stocked citrus and syrup swaps on near-miss recipes.
- iPhone Pro adds multi-recipe event prep, target-pour-cost menu pricing, and par-level reorder estimates with CSV export. Event shopping checks stock presence, not volume; reorder package counts are entered manually.

## Release handoff, 2026-11-25

- **iPhone release candidate.** [#32](https://github.com/aturnbough93-hue/PourSTL/pull/32) merged the Pro tools and the accessibility and scanner work from [#23](https://github.com/aturnbough93-hue/PourSTL/pull/23) and [#27](https://github.com/aturnbough93-hue/PourSTL/pull/27). The iOS 26.5 simulator passed the five previously failing or targeted UI cases on that baseline, and the unsigned device archive compiled.
- **Free and Pro.** Free includes its existing offline tools and scaling to 24 servings. Verified Pro access adds on-device package-price and yield costing, batches to 200, and CSV prep sheets. The costing and CSV unit tests and the Free and Pro simulator UI tests passed. [#33](https://github.com/aturnbough93-hue/PourSTL/pull/33) merged the test-only StoreKit cleanup fix; iOS tests and 6.9-inch simulator QA passed on that PR. Before release, complete a purchase through the app’s paywall, verify price and entitlement, and test restore, expiration and relaunch with the configured products in Apple’s sandbox.
- **Signing and App Store.** The project uses bundle ID `bar.pourstl.app`, version `1.0.0`, build `1`. This Mac has no valid signing identity. A physical-iPhone build needs an Apple team, signing identity and provisioning for Andrew’s iPhone. Confirm the ID and build number against App Store Connect, configure monthly and yearly products, and complete device checks, privacy and metadata before submission. The simulator build is separate from physical distribution.
- **Public site.** [#31](https://github.com/aturnbough93-hue/PourSTL/pull/31) merged the Free/Pro launch copy, updated support and privacy copy, and the account-free browser app at [pourstl.com/try](https://pourstl.com/try). All local website checks and the Cloudflare production build passed. The live `pourstl` Pages project is GitHub-connected, with automatic production deploys from `main` and previews enabled for branches. The public iPhone download link can be added once Apple provides it.
- **iPhone support links.** [#48](https://github.com/aturnbough93-hue/PourSTL/pull/48) replaced the GitHub Issues feedback link in Settings with links to [support](https://pourstl.com/support), the [privacy policy](https://pourstl.com/privacy), and the [canonical site](https://pourstl.com). Store recovery’s **Get help** uses the same support page.
- **Bar Assistant Worker.** [#30](https://github.com/aturnbough93-hue/PourSTL/pull/30) adds authenticated, standalone Worker tracing with 100% sampling and message/tool payload recording. Its five local runtime tests, TypeScript, formatting, and Wrangler dry-run checks passed. The Worker has no production deployment from this session. Its README lists the live session-grouping check. Codex review was requested on #23 and #30, Cursor on #27, and Copilot on #23.

## November 23 historical status

**Date:** 2026-11-23
**Status:** Free-tier core on main. Sites live at https://pourstl.com (canonical) and https://pourstl.pages.dev — both HTTP 200 with strong security headers (CSP, X-Frame-Options DENY, X-Content-Type-Options nosniff, Permissions-Policy, Referrer-Policy) confirmed today via curl. Bundle ID bar.pourstl.app on main. Open PRs: #23 (Fix scanner recovery, StoreKit test waits, and native accessibility — CI unstable on StoreKit), #26 (temporary StoreKit CI diagnostics — do not merge), #27 (label segmented pickers for QA). Native beta checklist items still pending Devin Mac Simulator verification. Devin payment failure from 2026-11-10 ($113.90) continues to block new sessions and Mac computer access. Devin status operational (all systems green). Devin Bots available for persistent coordination once payment resolved.

## Devin AI Updates (as of 2026-11-23)
- Devin status operational (PulsAPI: 12/12 components operational, 100% uptime last 30 days). macOS VMs + iOS Simulator + Computer Use fully supported. Payment still blocks new sessions for this account — resolve at app.devin.ai/settings/plans or Invoices to unlock Mac computer for simulator QA, Computer Use accessibility, TestFlight prep.
- Open PRs include #23 (accessibility + barcode + StoreKit test fixes; CI currently failing StoreKit entitlement timeout on one test), #27 (segmented picker labels for QA), #26 (diagnostics only, do not merge).
- Coordinate directly in Devin sessions for coding the app or website once unlocked. Use Devin Mac computer for full iOS 17+ simulator QA. Perplexity available for research support (docs, edge cases, cited lookups on bar units, accessibility, StoreKit).
- Devin Bots live for multi-week goals once account unlocked.

## Research Findings
- ios-app-builder skill active and ready for native SwiftUI PourSTL assistance (iOS 15+, SwiftUI only, App Store ready structure). skill-creator available if a dedicated pour-coordination or beta-enforcement skill is needed.
- Quality/security checks via CI remain relevant. Local-only data model holds. Barcode on main. Accessibility improvements in flight via #23 and #27.
- Website: pourstl.com confirmed as canonical. Strong security headers verified today (CSP default-src none, frame-ancestors none, etc.).

## Immediate Next Actions for Devin (macOS session once payment resolved)
1. Resolve Devin payment to unlock new sessions and Mac computer.
2. Full beta checklist verification on iPhone Simulator iOS 17+: boot, complete user flow (onboarding, search, what can I make, scaling/conversion, timer, shopping, custom recipes, deep links, settings, barcode scan), record session, Computer Use for accessibility (VoiceOver full nav, Dynamic Type AX5, Reduce Motion, contrast, touch targets ≥44pt). Review #23/#27 labels.
3. Review/fix/merge open PRs as appropriate (#23 after StoreKit CI green, #27 accessibility, close #26 after diagnostics). Do not merge unfinished drafts or diagnostics-only.
4. Run `xcodebuild test` + confirm CI green. Log checklist completions in commits + this file.
5. Spot-check unit conversions against real bar practice; use Perplexity for edge research.
6. Prep TestFlight notes once Apple enrollment/Team ID ready.
7. Log every change here and in GitHub. Handle any remaining site cleanup (barpour.pages.dev if still desired).
8. Consider spinning up a Devin Bot for ongoing PourSTL QA / rebrand / accessibility coordination.

## Beta Checklist Status (2026-11-23)
Still active. Native items remain unchecked until Devin Mac verification. Website checks continue to pass. Follow BETA_CHECKLIST.md fully before any archive/upload. Every change logged. Open accessibility PRs address part of the VoiceOver/labels requirement. StoreKit CI on #23 needs resolution before merge.

## Logging & Bot Coordination
This update by Grok coordination 2026-11-23. All changes logged in GitHub.

Bots / tools utilized this session (≥5):
- GitHub: get_me, get_repository_tree, get_file_contents (BETA_CHECKLIST, COORDINATION), list_pull_requests, list_issues, create_or_update_file (this log)
- Gmail: search (Devin AI / Pour updates, recent threads including payment and Bots)
- Web search: Devin status operational, Bots details
- Bash: curl website HTTP status + headers (pourstl.com and pourstl.pages.dev both 200, CSP/security headers)
- Skill review: ios-app-builder (SwiftUI App Store ready workflow) + skill-creator readiness
- Connected tool discovery (Gmail, GitHub)

Unassigned bots assigned to: Devin Mac Simulator full QA + accessibility testing (once payment resolved), PR review/fix for #23/#27 and diagnostics on #26, checklist enforcement, website quality re-check, Perplexity research support, security/privacy re-audit on any merges, logging all changes, potential Devin Bot for persistent coordination, iOS app builder assistance for any feature gaps. Create additional specialized bots as needed for builds.

See BETA_CHECKLIST.md, REVIEW.md, and prior entries. Devin next for coding the app/website and iOS testing on Mac after payment fix. All bots utilized.

## Previous entries
(See prior sections for 2026-11-22 and earlier details. Full historical log retained in previous versions of this file.)

---

# Previous Coordination Content (retained from 2026-11-22 and earlier)

# Pour App Coordination Log

**Date:** 2026-11-22
**Status:** Free-tier core on main. Sites live at https://pourstl.com (canonical) and https://pourstl.pages.dev — both HTTP 200 with strong security headers (CSP, X-Frame-Options DENY, X-Content-Type-Options nosniff, etc.) confirmed today. Bundle ID bar.pourstl.app on main. Open PRs: #23 (Fix scanner recovery, StoreKit test waits, and native accessibility — CI unstable on StoreKit), #26 (temporary StoreKit CI diagnostics — do not merge), #27 (label segmented pickers for QA). Native beta checklist items still pending Devin Mac Simulator verification. Devin payment failure from 2026-11-10 ($113.90) continues to block new sessions and Mac computer access. Devin Bots (launched Nov 17) available for persistent coordination once payment resolved. Devin status operational.

## Devin AI Updates (as of 2026-11-22)
- Devin status operational (status pages green). macOS VMs + iOS Simulator + Computer Use fully supported. Payment still blocks new sessions for this account — resolve at app.devin.ai/settings/plans or Invoices to unlock Mac computer for simulator QA, Computer Use accessibility, TestFlight prep.
- Open PRs include #23 (accessibility + barcode + StoreKit test fixes; CI currently failing StoreKit entitlement timeout on one test), #27 (segmented picker labels for QA), #26 (diagnostics only, do not merge).
- Coordinate directly in Devin sessions for coding the app or website once unlocked. Use Devin Mac computer for full iOS 17+ simulator QA. Perplexity available for research support (docs, edge cases, cited lookups on bar units, accessibility, StoreKit).
- Devin Bots live for multi-week goals once account unlocked.

## Research Findings
- ios-app-builder skill active and ready for native SwiftUI PourSTL assistance (iOS 15+, SwiftUI only, App Store ready structure). skill-creator available if a dedicated pour-coordination or beta-enforcement skill is needed.
- Quality/security checks via CI remain relevant. Local-only data model holds. Barcode on main. Accessibility improvements in flight via #23 and #27.
- Website: pourstl.com confirmed as canonical. Strong security headers verified today.

## Immediate Next Actions for Devin (macOS session once payment resolved)
1. Resolve Devin payment to unlock new sessions and Mac computer.
2. Full beta checklist verification on iPhone Simulator iOS 17+: boot, complete user flow (onboarding, search, what can I make, scaling/conversion, timer, shopping, custom recipes, deep links, settings, barcode scan), record session, Computer Use for accessibility (VoiceOver full nav, Dynamic Type AX5, Reduce Motion, contrast, touch targets ≥44pt). Review #23/#27 labels.
3. Review/fix/merge open PRs as appropriate (#23 after StoreKit CI green, #27 accessibility, close #26 after diagnostics). Do not merge unfinished drafts or diagnostics-only.
4. Run `xcodebuild test` + confirm CI green. Log checklist completions in commits + this file.
5. Spot-check unit conversions against real bar practice; use Perplexity for edge research.
6. Prep TestFlight notes once Apple enrollment/Team ID ready.
7. Log every change here and in GitHub. Handle any remaining site cleanup (barpour.pages.dev if still desired).
8. Consider spinning up a Devin Bot for ongoing PourSTL QA / rebrand / accessibility coordination.

## Beta Checklist Status (2026-11-22)
Still active. Native items remain unchecked until Devin Mac verification. Website checks continue to pass. Follow BETA_CHECKLIST.md fully before any archive/upload. Every change logged. Open accessibility PRs address part of the VoiceOver/labels requirement. StoreKit CI on #23 needs resolution before merge.

## Logging & Bot Coordination
This update by Grok coordination 2026-11-22. All changes logged in GitHub.

Bots / tools utilized this session (≥5):
- GitHub: get_me, get_repository_tree, get_file_contents (BETA_CHECKLIST, COORDINATION), list_pull_requests, pull_request_read (#23), create_or_update_file (this log)
- Gmail: search (Devin AI / Pour updates, recent threads including payment and Bots)
- Web search: Devin status operational, Mac EC2, Bots details
- Bash: curl website HTTP status + headers (pourstl.com and pourstl.pages.dev both 200, CSP/security headers)
- Skill review: ios-app-builder (SwiftUI App Store ready workflow) + skill-creator readiness
- Connected tool discovery (Gmail, GitHub)

Unassigned bots assigned to: Devin Mac Simulator full QA + accessibility testing (once payment resolved), PR review/fix for #23/#27 and diagnostics on #26, checklist enforcement, website quality re-check, Perplexity research support, security/privacy re-audit on any merges, logging all changes, potential Devin Bot for persistent coordination, iOS app builder assistance for any feature gaps. Create additional specialized bots as needed for builds.

See BETA_CHECKLIST.md, REVIEW.md, and prior entries. Devin next for coding the app/website and iOS testing on Mac after payment fix. All bots utilized.

## Previous entries
(See prior sections for 2026-11-21 and earlier details. Full historical log retained in previous versions of this file.)

---

# Previous Coordination Content (retained from 2026-11-21 and earlier)

[Full historical content preserved in git history; this update prepends the 2026-11-23 log.]
