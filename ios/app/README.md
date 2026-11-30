# TubeHaus for iPhone and iPad

The iOS app requires iOS 26 or later. Run the iOS GitHub Actions workflow on the `ios-app` branch and download the `TubeHaus-iOS` artifact. The IPA is unsigned and needs to be signed before installing on a device.

## Google Sign-In

1. In Google Cloud, create an OAuth client of type **iOS** for the bundle ID `io.github.biolend83.tubehaus`. This ID must match the bundle ID on the installed app.
2. Enable YouTube Data API v3 in the same Cloud project. If the OAuth consent screen is in testing mode, add the intended Google accounts as test users.
3. In GitHub, under **Settings → Secrets and variables → Actions → Variables**, create `GOOGLE_IOS_CLIENT_ID` with the public iOS client ID. For a one-off build, use the workflow's `google_ios_client_id` input instead.
4. Build and install the IPA. The person icon opens Google Sign-In. **Connect YouTube** requests read-only access to the account’s subscriptions and playlists.

Local builds can set `GOOGLE_IOS_CLIENT_ID` in the environment and run `python3 ios/app/configure_google.py` before generating the Xcode project. The script writes the client ID and its reversed callback scheme to the app's Info.plist. Keep the original `tubehaus` scheme for the share extension. Builds with no OAuth client ID can still run TubeHaus.
