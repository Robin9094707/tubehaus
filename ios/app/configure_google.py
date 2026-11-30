"""Configure the public iOS OAuth client ID and callback URL before running xcodegen."""
import os
from pathlib import Path
import plistlib
import re


def main():
    client_id = os.environ.get("GOOGLE_IOS_CLIENT_ID", "").strip()
    if not client_id:
        if os.getenv("GITHUB_ACTIONS") == "true":
            print("::warning::GOOGLE_IOS_CLIENT_ID is unset. Google Sign-In is disabled in this build.")
        else:
            print("Google Sign-In is disabled in this build.")
        return

    if not re.fullmatch(r"[0-9]+-[A-Za-z0-9_-]+\.apps\.googleusercontent\.com", client_id):
        raise SystemExit("GOOGLE_IOS_CLIENT_ID must be a Google OAuth client ID of type iOS.")

    path = Path(__file__).with_name("Info.plist")
    with path.open("rb") as source:
        settings = plistlib.load(source)
    settings["GIDClientID"] = client_id
    url_types = [entry for entry in settings["CFBundleURLTypes"] if entry.get("CFBundleURLName") != "Google"]
    url_types.append({
        "CFBundleURLName": "Google",
        "CFBundleURLSchemes": [".".join(reversed(client_id.split(".")))],
    })
    settings["CFBundleURLTypes"] = url_types
    with path.open("wb") as destination:
        plistlib.dump(settings, destination, sort_keys=False)


if __name__ == "__main__":
    main()
