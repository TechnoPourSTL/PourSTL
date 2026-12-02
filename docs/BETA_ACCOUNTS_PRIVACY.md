# Accounts and sync privacy release checks

Update the public privacy page and App Store Connect disclosures for the account-enabled candidate. The current public policy describes the shipped local-storage version. Review the signed candidate and the actual backend settings before publishing account-related claims.

## Verify data handling

| Data | Check before release |
| --- | --- |
| Account and authentication | Confirm which address an Apple sign-in shares, including Apple’s private relay option, and which email and ID the email sign-in flow stores. Verify whether the provider retains operational events, IP addresses, or related identifiers. |
| Synced user content | Inspect the candidate payload for My Bar inventory, including saved product barcodes, custom recipes, favorites, and Shopping. Verify which additional fields sync, including any notes, bottle costs, quantities, or menu prices. Confirm per-account server authorization and whether a local import sends existing data after confirmation. |
| Device-only features | Verify where guest data, venue state, settings, costing details, camera frames, and Bar Assistant questions are processed. Keep their disclosures consistent with the candidate. The separate Bar Assistant API has its own existing disclosure. |
| Deletion and retention | Exercise Settings → Account → Delete Account with disposable email and Apple identities. Confirm deletion of the auth user and its synced records, session invalidation, Apple token revocation, and what remains in backups, audit logs or provider logs. Confirm actual retention and disclose it. |
| Pro purchases | Confirm payment handling and what purchase data the app or backend retains, and verify the archived app’s subscription management link and account deletion messaging. |

## Draft copy for the revised public policy

Use the following as a starting point once the corresponding behavior and provider settings are verified. Keep the existing disclosures for the website, web app, and separate Bar Assistant API. Update the older iPhone policy and the public App Store listing draft to describe the new account features when preparing them for this build.

- **Accounts and sync.** If you create a PourSTL account, we use your email address and account identifier to sign you in and help you recover access. If you choose Sign in with Apple, Apple may give us a private relay address. When you save account data, PourSTL stores your My Bar inventory, custom recipes, favorites, and shopping lists in our Supabase-hosted account service so you can use them on your iPhones. If you choose to import data from a previous install, the records you import are added to your account.
- **Removing your account.** Open Settings → Account → Delete Account in the iPhone app to delete your PourSTL account and its synced records. State the verified deletion timeline and how long provider logs and backups may retain copies. Apple manages App Store subscriptions separately. You can manage your subscription in your Apple account settings.
- **Barcode scanning and sharing.** Camera images and barcode recognition stay on your device. Saved barcode numbers sync as part of the inventory you save to your account. The iOS share sheet sends the selected content to the destination you choose.

Review App Store Connect data types for **Email Address**, **User ID**, **Other User Content**, and any additional data actually collected. Confirm purpose, linkage and tracking answers against the app and provider logs. Check the signed app’s privacy manifest and linked SDK manifests. Verify the live privacy URL before review. [Apple privacy details](https://developer.apple.com/app-store/app-privacy-details/) · [Apple account deletion guidance](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion/)
