# Test PourSTL

Open [PourSTL Web](https://pourstl.com/try) from a phone or computer. The web app works without an account and stores recipes, favorites, inventory, and shopping data in that browser. On iPhone, use Safari’s Share menu and choose Add to Home Screen for an app icon.

Open **Bar Assistant** in the web header and try “What can I make?” or “Scale the Negroni for 4.” After the app has cached, try again offline. Close and reopen the assistant to verify that the conversation clears. It uses local rules and does not call the separate Worker.

## Download the native simulator app

A Mac with Xcode and an installed iOS Simulator runtime is required. This is an unsigned **iOS Simulator** app, not an iPhone installation or TestFlight build.

1. Open [Quality checks in GitHub Actions](https://github.com/aturnbough93-hue/PourSTL/actions/workflows/ci.yml), choose a successful run from the last 14 days for the desired commit, and download **PourSTL-Simulator** from Artifacts. Artifacts expire 14 days after the run. Actions downloads may require GitHub sign-in and repository access.
2. Extract the artifact. It contains `PourSTL-Simulator.zip`, `build-manifest.json`, and this guide. The manifest records the source commit, Release configuration, native platform, minimum OS, SDK, Xcode version, test counts, archive SHA-256, and actual architectures. The archive supports Apple Silicon (`arm64`) and Intel (`x86_64`) simulators.
3. On the Mac, open Xcode → Settings → Components and install an iOS runtime at least as new as `minimumOSVersion` in the manifest. Prefer the runtime used by that run's Xcode. Open Simulator and boot an iPhone.
4. In Terminal, change to the extracted artifact directory, verify and extract the app, then install it:

   ```bash
   python3 - <<'PY'
   import hashlib, json
   from pathlib import Path
   manifest = json.loads(Path('build-manifest.json').read_text())
   digest = hashlib.sha256(Path('PourSTL-Simulator.zip').read_bytes()).hexdigest()
   assert digest == manifest['archiveSHA256'], 'Archive checksum does not match'
   assert manifest['nativePlatform'] == 'iPhoneSimulator'
   print('Testing commit', manifest['sourceCommit'])
   print('Architectures:', ', '.join(manifest['architectures']))
   PY
   ditto -x -k PourSTL-Simulator.zip .
   xcrun simctl list devices booted
   xcrun simctl install booted PourSTL.app
   xcrun simctl launch booted bar.pourstl.app
   ```

   If several simulators are booted, replace `booted` with the selected device's UDID from the list. If you see an architecture/runtime error, check the manifest and select a compatible simulator. Simulator apps cannot be opened directly on macOS.

The downloadable Release app follows normal onboarding and saves data between launches. Automated test flags are disabled in Release. To reset the simulator app, use `xcrun simctl uninstall booted bar.pourstl.app` and reinstall; this deletes that simulator's PourSTL data. To update without resetting, install the new app over the old one.

The Release artifact does not carry Xcode's local StoreKit session. Subscription prices may be unavailable there until real App Store products exist. The free recipe, inventory, shopping, and timer functions remain usable.

## Run the app and billing tests from source

1. Check out the desired commit and open `PourSTL.xcodeproj` in Xcode.
2. Select the **PourSTL** shared scheme and an iPhone simulator, then Run. The project's minimum deployment target is iOS 17; use Xcode compatible with the project's Swift and installed SDK.
3. For local subscription testing, edit the scheme → Run → Options and confirm **StoreKit Configuration = PourSTL.storekit**. Use Debug. Local StoreKit transactions are simulated; they do not create App Store products or charge a payment method.
4. Use Xcode's StoreKit transaction manager to clear transactions, test purchase/cancellation/restore/expiration, and confirm Pro status updates. To test billing grace, open `PourSTL.storekit` and choose **Editor → Enable Billing Retry on Renewal** and **Editor → Enable Billing Grace Period**, then buy a subscription and wait for it to renew: Pro should stay active until the grace period ends, then lock. Keep ordinary free workflows usable before any purchase. If testing outside a local StoreKit session, cancel unexpected payment/account prompts and establish the intended Apple sandbox configuration first.

The **PourSTLQA** scheme uses the same local configuration. Debug UI tests use explicit Free and Pro fixtures, isolated from StoreKit transaction history. They cover dismissing the upgrade sheet without buying, the Free gate on **Costing & Batch Prep**, and the Pro price editor and batch controls. They do not exercise a purchase. StoreKit tests exercise simulated local transactions separately. Release builds use normal StoreKit entitlement checks and ignore the UI test fixtures.

Reproduce CI on a Mac with Xcode:

```bash
bash scripts/test_ios.sh
bash scripts/qa_simulator_pass.sh
```

The first script runs unit tests and builds a universal Release simulator archive, with a manifest and checksum. The second runs unit and UI tests serially on an available iPhone 16 Pro Max or iPhone 17 Pro Max simulator and produces eight 1320×2868 testing screenshots plus a checklist. Both choose an iOS 17+ runtime compatible with the selected Xcode's simulator SDK, prefer its matching major/minor version, and print the actual SDK/runtime. A newer runtime installed by another Xcode is not silently selected. Both fail when tests are missing or failing. They print artifact locations; repeated runs keep separate output folders.

Download **qa-simulator-pass** from the [Simulator QA pass workflow](https://github.com/aturnbough93-hue/PourSTL/actions/workflows/qa-simulator-pass.yml) for the **same commit** as the app artifact. Its `qa-results.md`, `PourSTLQA.xcresult`, test summary, build log, and screenshots show the checks actually performed. CI artifact retention is 14 days for the app and QA package. Images checked into `qa/screenshots` came from an older barcode QA run; use current run artifacts as evidence for the current app.

## Test on a physical iPhone

There is no signed iPhone installer in the simulator artifact. To install directly, connect an iPhone to a Mac, enable Developer Mode if prompted, select it in Xcode, set a development team in Signing & Capabilities, and Run the **PourSTL** scheme. Use a team and bundle identifier provisioned for that device. Xcode's free Personal Team provisioning has device/capability and expiration limits; Apple documents the current limits in Xcode.

For testers who do not have Xcode, use TestFlight after an Apple Developer team, App Store Connect app, distribution signing, and an uploaded build are configured. A successful simulator build does not complete those steps. Live purchases additionally need actual App Store Connect products and Apple sandbox testing; the repository's local product configuration does not register them.

## Personal testing checklist

Record the commit from `build-manifest.json` or Xcode, device model, OS version, exact steps, expected/actual behavior, and a screenshot when reporting a problem. Use sample data while testing and verify persistence before relying on stored inventory.

- Complete onboarding, browse/search classics, favorite a recipe, and verify favorites after relaunch.
- Add bottles to My Bar, toggle in-stock and low-stock states, and confirm “What can I make” changes. Matching checks ingredient availability, not remaining bottle quantities.
- Open a recipe, confirm Free scaling stops at 24 servings, switch oz/ml, start/pause/reset the timer, share a recipe, and add missing ingredients to Shopping. Add/delete shopping items and check persistence after relaunch.
- With Pro active, open **Costing & Batch Prep**, set a batch size up to 200, and enter a package price and usable yield. Confirm the price is reused for the same ingredient and unit, and that a partial estimate is labeled as such. Export a CSV and check the scaled measures, optional ingredients and notes.
- Make a variation of a classic, save it, and confirm the original is unchanged. Create/edit a custom recipe and confirm it persists.
- Open **More features → Bar Assistant** and try the starter questions with the device offline. The iPhone assistant uses on-device rules and does not call the separate Worker. Verify responses against the recipe; it does not assess allergies or alcohol safety.
- Change appearance and preferred units. Try larger text and VoiceOver, and verify controls remain usable.
- In Settings → Support, confirm that **Get support**, **Privacy policy**, and **PourSTL website** open [support](https://pourstl.com/support), [privacy](https://pourstl.com/privacy), and the [canonical home page](https://pourstl.com) in the browser. If the store-recovery screen appears, its **Get help** should open the same support page.
- On a physical iPhone, test the camera permission prompt, allow/deny/Settings return, known and unknown barcodes, ambiguous eight-digit codes, duplicate prevention, cancel-and-rescan, torch, rotation, and background/foreground. Manual barcode entry is available when camera access is unavailable.
- On a physical iPhone, try airplane mode and timer behavior while backgrounded; simulator navigation tests do not establish camera or real device lifecycle behavior.
- In a local StoreKit session or established Apple sandbox, verify purchase cancellation, purchase, restore, revocation/expiration, and continued access to free features. Check that Pro stays active through a billing grace period in a local StoreKit session (step 4 above), or in the sandbox only if Billing Grace Period is on in App Store Connect. Do not use live billing for personal QA.

Voice search, cloud sync, and App Store distribution are not delivered by the simulator build. The QA report explicitly marks physical-device work still required; a green simulator workflow does not imply launch or App Store approval.
