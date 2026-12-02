# Defaults from Firebase

Pulse Remote can download three defaults from [Firebase Remote Config](https://firebase.google.com/docs/remote-config), so you can change them without building a new APK:

| Remote Config key | Used for |
| --- | --- |
| `lovense_developer_token` | Lovense remote play: developer token |
| `lovense_website_name` | Lovense remote play: Website Name |
| `relay_url` | Partner play: relay address, e.g. `wss://relay.example.com/ws` |

Each value is used in this order:

1. **Entered in the app** (remote play settings, or the partner relay address).
2. **Firebase**, when the value is set and not empty. The app uses the last values it downloaded straight away (they work offline), fetches new ones at start-up at most once an hour, and picks up changes you publish while it's open.
3. **Built into the APK** from `dart_defines.json` (`LOVENSE_DEVELOPER_TOKEN`, `LOVENSE_WEBSITE_NAME`, `PULSE_RELAY_URL`).

So if Firebase can't be reached, isn't set up in the build, or a key is empty, the app falls back to the build-time value. A relay address that isn't a `ws://` or `wss://` address is ignored. In the app, **Use built-in** (remote play) and **Use default** (partner relay) drop what you entered and go back to Firebase or the build.

## Set up

The app connects to Firebase with four IDs from your `dart_defines.json`. There's no `google-services.json` and no Firebase Gradle plugin, so nothing Firebase-specific goes into git.

1. Sign in and create a project (or use an existing one):
   ```sh
   firebase login
   firebase projects:create your-project-id
   ```
2. Register the Android app with the app ID your build uses (see [Two installs](../README.md#two-installs-prod-and-dev)):
   ```sh
   firebase apps:create android "Pulse Remote" --package-name your.app.id --project your-project-id
   ```
   Register `your.app.id.dev` the same way if you want the dev build to have its own entry.
3. Print the app's config and copy four values from it:
   ```sh
   firebase apps:sdkconfig android --project your-project-id
   ```
   | In the output | Goes in `dart_defines.json` as |
   | --- | --- |
   | `current_key` (starts with `AIza`) | `FIREBASE_API_KEY` |
   | `mobilesdk_app_id` (`1:…:android:…`) | `FIREBASE_APP_ID` |
   | `project_id` | `FIREBASE_PROJECT_ID` |
   | `project_number` | `FIREBASE_SENDER_ID` |

   Don't save that output inside the repo.
4. In the [Firebase console](https://console.firebase.google.com/), open **Remote Config**, choose the **Client** tab (not **Server**, which is only for back-end code and never reaches the app), and add the three keys above as **String** parameters. Leave any of them empty to use the build-time value. Click **Publish changes**.
5. Build with `tool/build_apk.sh`. It checks the four IDs and leaves Firebase out (with a warning) if any is missing or malformed.

## Privacy and security

- Remote Config values reach every copy of the app. Anyone who has your APK can pull the IDs out of it and fetch the values, **including the developer token**. This keeps the token out of the APK file and git, and lets you change it, but doesn't make it secret from the people you give the app to. Only give the app to people you'd trust with the token.
- To limit misuse of the Firebase API key, restrict it in Google Cloud console (APIs & Services → Credentials) to Android apps with your package name and signing certificate's SHA-1, and to the Firebase Remote Config and Firebase Installations APIs.
- If the token leaks, create a new one in the Lovense developer dashboard and publish it in Remote Config; apps pick it up without an update.
