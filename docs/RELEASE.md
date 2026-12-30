# Before release

Things only the account owner can do. None of them need code beyond the values shown.

| Step | Where | What changes in the project |
|---|---|---|
| Join the Apple Developer Program | developer.apple.com | `DEVELOPMENT_TEAM` in `project.yml` |
| Choose the final bundle ID | Certificates, Identifiers & Profiles | Replace `com.pdf100.app` everywhere, including the app group and `Store.productID` |
| Create the app group `group.com.pdf100.app` | Identifiers | Used by the share menu |
| Create the unlock and its prices | App Store Connect, see `PRICING.md` | none |
| Create an AdMob app, one banner and one interstitial unit | admob.google.com | `GADApplicationIdentifier` in `project.yml`, and `Ads.Unit` in `App/Sources/Store/Ads.swift` |
| Publish the consent messages (Europe and US states, plus the iOS tracking explainer) | AdMob, Privacy & messaging | none |
| Fill in the App Privacy form | App Store Connect | Files: not collected. Ads: as listed in Google's SDK disclosure |
| Host a privacy policy page | your website | Link it in App Store Connect, and put its address in `policy` in `App/Sources/Shell/SettingsView.swift`. Settings shows the link once it's filled in |
| Answer the encryption question for export | App Store Connect | The app locks files with its own AES-256 (from qpdf), not only with what iOS has built in. `ITSAppUsesNonExemptEncryption` in `project.yml` says `false` now. Keep that only if Apple's questions come out as exempt for you |

**Never release with the test ad IDs.** The IDs in the project now are Google's public samples and earn nothing.

Run `scripts/project.sh` after editing `project.yml`.
