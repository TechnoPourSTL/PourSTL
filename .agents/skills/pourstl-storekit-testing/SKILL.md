---
name: pourstl-storekit-testing
description: Diagnose StoreKit test failures and validate PourSTL entitlement changes, including billing grace periods.
---

# PourSTL StoreKit testing

- **Cold-start stall:** On a fresh install with no transaction history, `storekitd` does a one-time transaction sync before answering the first `Transaction.currentEntitlements` query. Without a warm-up, the first `ProEntitlementStore.start()` reaches that query via `refreshEntitlements()` and can appear to hang for minutes.
- **Warm up once:** In [`PourSTLTests/ProEntitlementTests.swift`](../../../PourSTLTests/ProEntitlementTests.swift), `ProEntitlementStoreTests.setUp()` resets the shared `SKTestSession` only once and uses `clearTransactions()` between tests. It calls `finishFirstEntitlementSync()` before starting the store. That helper reads entitlements through `storeKitProductIDs()` once per test process, with a 600-second stall limit. Don't call `AppStore.sync()` in setup.
- **Bound later waits:** Use `raceAgainstDeadline` via `StoreKitEntitlementReader.read`, `bounded`, or `waitUntil` as appropriate. The helper uses unstructured tasks so the caller can stop waiting even if StoreKit ignores cancellation. The normal stall limit is 300 seconds. A `nil` result means a timeout, not an empty entitlement set; fail the test instead of retrying a wedged read.
- **Use typed fixture settings:** Set `SKTestSession.shouldEnterBillingRetryOnRenewal` and `billingGracePeriodIsEnabled` to enable billing grace period. Their Objective-C names are `billingRetryOnRenewalEnabled` and `billingGracePeriodEnabled`; don't pass the Swift names to `setValue(_:forKey:)`.
- **Prove grace-period access:** Before asserting Pro, wait for `.inGracePeriod`, a verified transaction with an expiration date in the past, and verified renewal info with a grace-period expiration date still in the future. An unexpired transaction can unlock Pro without exercising the grace-period path.
- **Use verified payloads:** In production entitlement code, unwrap `VerificationResult` by matching `.verified` before reading the transaction or renewal info. Do not use `unsafePayloadValue` on the entitlement path.
- **Check the shared schemes:** Xcode 26.6 resolves the root `PourSTL.storekit` fixture with the scheme identifier `../../PourSTL.storekit`, not `../PourSTL.storekit`. After regenerating schemes, verify that **Run → Options → StoreKit Configuration** selects `PourSTL.storekit` in both `PourSTL` and `PourSTLQA`.
- **Verify in CI:** Run the full StoreKit group (`ProEntitlementStoreTests`) in the **iOS tests and downloadable simulator app** CI job ([`scripts/test_ios.sh`](../../../scripts/test_ios.sh)). Local restore can stall, and even 8 of 9 local tests failing with `SKInternalErrorDomain Code=3` is not a regression signal on its own. A passing re-run alone doesn't establish a fix. Check the first-sync timing, XCTest result bundle, and full-group CI results on the changed commit.
