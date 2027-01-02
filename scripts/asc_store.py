#!/usr/bin/env python3
"""The page of Ski Apex on the App Store, from the files in store/.

TASK says what to do:

  store-check        reads what App Store Connect has and says what is missing or different from
                     the files. Changes nothing.
  store-texts        writes the texts, the addresses, the categories, the answers for the age
                     rating and the notes for the review on the version being prepared (makes
                     it, when there is none). From the second version on, what is new in it too
                     (store/whats-new.<language>.txt).
  store-screenshots  puts the pictures of store/screenshots/<language>/ in place of the ones there.

Nothing is sent to review from here: that is done by hand on App Store Connect, as are the answers
about privacy, the price, the countries and the account for the reviewer (see store/README.md).

Nothing personal is printed: of who the review can reach, and of the copyright line, only whether
they are there. The logs of this repository are public.

Environment: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (the .p8 text), TASK. Needs PyJWT and cryptography.
"""

import hashlib
import json
import os
import struct
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

from asc_setup import app_with, call, need, soft

STORE = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "store")
# The states in which a version, and what is said of the app, can still be written.
OPEN = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}
# How long each text may be.
LIMITS = {"name": 30, "subtitle": 30, "promo": 170, "keywords": 100, "description": 4000}
# What is new in this version: Apple takes it from the second version on, so it may be missing.
NEWS, NEWS_LIMIT = "whats-new", 4000
# The slot of App Store Connect a picture goes to, by its size in pixels (upright).
SLOTS = {
    (1179, 2556): "APP_IPHONE_61", (1206, 2622): "APP_IPHONE_61",
    (1260, 2736): "APP_IPHONE_67", (1290, 2796): "APP_IPHONE_67", (1320, 2868): "APP_IPHONE_67",
    (1284, 2778): "APP_IPHONE_65", (1242, 2688): "APP_IPHONE_65",
    (422, 514): "APP_WATCH_ULTRA", (410, 502): "APP_WATCH_ULTRA", (416, 496): "APP_WATCH_SERIES_10",
    (396, 484): "APP_WATCH_SERIES_7", (368, 448): "APP_WATCH_SERIES_4", (312, 390): "APP_WATCH_SERIES_3",
}


def quiet(status, data, what):
    """Like `soft`, for a call that carries something personal (who the review can reach). Of
    what went wrong only the code and the field are said: the words of Apple may repeat what
    was sent, and the logs of this repository are public."""
    if status >= 300:
        said = sorted({" ".join(str(part) for part in (e.get("code") or e.get("status") or "?", (e.get("source") or {}).get("pointer")) if part)
                       for e in data.get("errors", [])})
        print(f"!! {what}: {status} " + "; ".join(said))
        return None
    return data


def listing():
    with open(os.path.join(STORE, "listing.json"), encoding="utf-8") as f:
        return json.load(f)


def text(field, lang):
    """A text of the store in a language ("it", "en"); empty when there is no such file."""
    path = os.path.join(STORE, f"{field}.{lang}.txt")
    if not os.path.exists(path):
        return ""
    with open(path, encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n").strip()


def texts_fit(config):
    """The texts are there and within what Apple takes. The names of what is not."""
    wrong = []
    for lang in config["locales"].values():
        for field, limit in LIMITS.items():
            length = len(text(field, lang))
            if length == 0 or length > limit:
                wrong.append(f"{field}.{lang} ({length} of {limit})")
        if len(text(NEWS, lang)) > NEWS_LIMIT:
            wrong.append(f"{NEWS}.{lang} ({len(text(NEWS, lang))} of {NEWS_LIMIT})")
    return wrong


def query(path, **params):
    return path + "?" + urllib.parse.urlencode(params)


def state_of(record):
    a = record["attributes"]
    return a.get("appVersionState") or a.get("state") or a.get("appStoreState") or "?"


def versions(app_id):
    found = need(*call("GET", query(f"apps/{app_id}/appStoreVersions", **{"filter[platform]": "IOS", "limit": 20})),
                 "versions")["data"]
    return sorted(found, key=lambda v: v["attributes"].get("createdDate") or "", reverse=True)


def open_version(app_id):
    return next((v for v in versions(app_id) if state_of(v) in OPEN), None)


def open_info(app_id):
    infos = need(*call("GET", query(f"apps/{app_id}/appInfos", include="primaryCategory,secondaryCategory")), "app infos")["data"]
    return next((i for i in infos if state_of(i) in OPEN), infos[0] if infos else None)


def related(record, name):
    data = ((record.get("relationships") or {}).get(name) or {}).get("data")
    return data["id"] if data else None


def compare(label, there, here):
    """One line on a text: whether App Store Connect has it, and whether it is the one of the files."""
    there, here = (there or "").replace("\r\n", "\n").strip(), (here or "").strip()
    if not there:
        print(f"   {label}: EMPTY there ({len(here)} characters in the files)")
    elif there == here:
        print(f"   {label}: as in the files ({len(there)} characters)")
    else:
        print(f"   {label}: DIFFERENT from the files ({len(there)} characters there, {len(here)} in the files)")
    return bool(there) and there == here


# MARK: Check

def check(app):
    config = listing()
    app_id = app["id"]
    a = app["attributes"]
    print(f"App: {a.get('name')} ({app_id}), first language {a.get('primaryLocale')}")
    print(f"Content of others declared: {a.get('contentRightsDeclaration') or 'NOT ANSWERED'}")
    wrong = texts_fit(config)
    print("Texts in store/: " + ("all there and within the limits" if not wrong else "TO FIX " + ", ".join(wrong)))

    # What is said of the app whatever the version: name, subtitle, privacy, categories, age.
    info = open_info(app_id)
    if info:
        print(f"\nAbout the app ({state_of(info)}): age rating {info['attributes'].get('appStoreAgeRating') or 'NOT SET'}")
        for name in ("primaryCategory", "secondaryCategory"):
            there = related(info, name)
            print(f"   {name}: {there or 'NOT SET'}" + ("" if there == config.get(name) else f" (the files say {config.get(name)})"))
        locals_ = need(*call("GET", f"appInfos/{info['id']}/appInfoLocalizations"), "app info texts")["data"]
        by_locale = {l["attributes"]["locale"]: l["attributes"] for l in locals_}
        for locale, lang in config["locales"].items():
            there = by_locale.get(locale)
            if not there:
                print(f" {locale}: NOT THERE")
                continue
            print(f" {locale}: name «{there.get('name')}»")
            compare("subtitle", there.get("subtitle"), text("subtitle", lang))
            compare("privacy policy address", there.get("privacyPolicyUrl"), config["privacyPolicyUrl"])
        age = soft(*call("GET", f"appInfos/{info['id']}/ageRatingDeclaration"), "age rating")
        if age and age.get("data"):
            answers = age["data"]["attributes"]
            said = {k: v for k, v in answers.items() if v not in (None, "NONE", False)}
            left = [k for k, v in answers.items() if v is None and "Override" not in k and k not in (
                "kidsAgeBand", "gracRatingClassificationNumber", "developerAgeRatingInfoUrl")]
            print(f" Age rating answers: {len(answers) - len(left)} given, {len(left)} not given"
                  + (f"; other than no: {said}" if said else ""))
            if left:
                print("   not given: " + ", ".join(sorted(left)))
            proposed = config.get("ageRating") or {}
            other = sorted(k for k, v in proposed.items() if answers.get(k) != v)
            print("   as in the files: " + ("all" if not other else "NOT " + ", ".join(other)))

    # The versions, and the one that can be written.
    all_versions = versions(app_id)
    print("\nVersions: " + (", ".join(f"{v['attributes'].get('versionString')} {state_of(v)}" for v in all_versions) or "NONE"))
    version = next((v for v in all_versions if state_of(v) in OPEN), None)
    if not version:
        print("No version is being prepared: store-texts makes one.")
    else:
        va = version["attributes"]
        print(f"Being prepared: {va.get('versionString')} (the files are for {config['version']}), release {va.get('releaseType')}, "
              f"copyright {'there' if va.get('copyright') else 'EMPTY'}")
        build = soft(*call("GET", f"appStoreVersions/{version['id']}/build"), "build")
        number = ((build or {}).get("data") or {}).get("attributes", {}).get("version")
        print(f"   build: {number or 'NONE CHOSEN'}")
        locals_ = need(*call("GET", f"appStoreVersions/{version['id']}/appStoreVersionLocalizations"), "version texts")["data"]
        by_locale = {l["attributes"]["locale"]: l for l in locals_}
        for locale, lang in config["locales"].items():
            there = by_locale.get(locale)
            if not there:
                print(f" {locale}: NOT THERE")
                continue
            print(f" {locale}:")
            ta = there["attributes"]
            compare("description", ta.get("description"), text("description", lang))
            compare("keywords", ta.get("keywords"), text("keywords", lang))
            compare("promotional text", ta.get("promotionalText"), text("promo", lang))
            # Asked only of a version that comes after another.
            if len(all_versions) > 1 and text(NEWS, lang):
                compare("what is new", ta.get("whatsNew"), text(NEWS, lang))
            compare("support address", ta.get("supportUrl"), config["supportUrl"])
            compare("marketing address", ta.get("marketingUrl"), config["marketingUrl"])
            sets = need(*call("GET", query(f"appStoreVersionLocalizations/{there['id']}/appScreenshotSets", limit=50)), "pictures")["data"]
            counts, filled, waiting = [], [], []
            for one in sets:
                kind = one["attributes"]["screenshotDisplayType"]
                shots = need(*call("GET", query(f"appScreenshotSets/{one['id']}/appScreenshots", limit=50)), "pictures")["data"]
                counts.append(f"{kind} {len(shots)}")
                if shots:
                    filled.append(kind)
                taken, other = delivered(shots)
                if other:
                    waiting.append(f"{kind}: {len(shots) - taken} not taken in ({', '.join(other)})")
            print("   pictures: " + (", ".join(counts) or "NONE") + f"; in the files {len(pictures(lang))}")
            for line in waiting:
                print("   !! " + line)
            if not any(kind.startswith("APP_IPHONE") for kind in filled):
                print("   !! no iPhone pictures: the App Store asks for one at least, of an iPhone with Dynamic Island")
            if not any(kind.startswith("APP_WATCH") for kind in filled):
                print("   !! no Apple Watch pictures: asked of an app that has one for the Watch")
        for locale in by_locale:
            if locale not in config["locales"]:
                print(f" {locale}: there, and not in the files")
        detail = soft(*call("GET", f"appStoreVersions/{version['id']}/appStoreReviewDetail"), "review details")
        d = ((detail or {}).get("data") or {}).get("attributes")
        if not d:
            print("For the review: NOTHING WRITTEN")
        else:
            contact = all(d.get(k) for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail"))
            print(f"For the review: who to reach {'there' if contact else 'INCOMPLETE'}, "
                  f"account to try {'there' if d.get('demoAccountName') and d.get('demoAccountPassword') else 'NOT GIVEN'} "
                  f"(said to be needed: {d.get('demoAccountRequired')})")
            compare("notes", d.get("notes"), text_file("review-notes.txt"))

    # Price and countries.
    # An app with no price yet still answers for its schedule: it is its prices that are not there.
    prices = call("GET", query(f"appPriceSchedules/{app_id}/manualPrices", include="appPricePoint", limit=10))
    if prices[0] >= 300 or not prices[1].get("data"):
        print("\nPrice: NOT SET")
    else:
        points = [i["attributes"].get("customerPrice") for i in prices[1].get("included", []) if i["type"] == "appPricePoints"]
        print(f"\nPrice: set ({', '.join(str(p) for p in points) or 'amount not read'})")
    availability = call("GET", f"apps/{app_id}/appAvailabilityV2")
    if availability[0] >= 300:
        print("Countries: NOT SET")
    else:
        some = soft(*call("GET", query(f"appAvailabilities/{availability[1]['data']['id']}/territoryAvailabilities", limit=1)), "countries")
        total = (((some or {}).get("meta") or {}).get("paging") or {}).get("total")
        print(f"Countries: set ({total if total is not None else '?'} of them; new ones "
              f"{'too' if availability[1]['data']['attributes'].get('availableInNewTerritories') else 'not'})")

    builds = soft(*call("GET", query("builds", **{"filter[app]": app_id, "sort": "-uploadedDate", "limit": 3})), "builds")
    if builds:
        print("Newest builds: " + (", ".join(
            f"{b['attributes'].get('version')} {b['attributes'].get('processingState')}" + (" expired" if b["attributes"].get("expired") else "")
            for b in builds["data"]) or "none"))
    print("\nBy hand on App Store Connect, not readable from here: the answers about privacy (store/privacy-labels.md) "
          "and the declaration for the European Union (Digital Services Act).")


def text_file(name):
    path = os.path.join(STORE, name)
    if not os.path.exists(path):
        return ""
    with open(path, encoding="utf-8") as f:
        return f.read().replace("\r\n", "\n").strip()


# MARK: Texts

def write_texts(app):
    config = listing()
    wrong = texts_fit(config)
    if wrong:
        sys.exit("The texts in store/ are missing or too long: " + ", ".join(wrong))
    app_id = app["id"]
    relation = {"data": {"type": "apps", "id": app_id}}

    version = open_version(app_id)
    if not version:
        version = need(*call("POST", "appStoreVersions", {"data": {
            "type": "appStoreVersions", "attributes": {"platform": "IOS", "versionString": config["version"]},
            "relationships": {"app": relation}}}), "make the version")["data"]
        print(f"Version {config['version']}: made")
    elif version["attributes"].get("versionString") != config["version"]:
        need(*call("PATCH", f"appStoreVersions/{version['id']}", {"data": {
            "type": "appStoreVersions", "id": version["id"], "attributes": {"versionString": config["version"]}}}), "name the version")
        print(f"Version: now {config['version']}")
    else:
        print(f"Version {config['version']}: already there")
    version_id = version["id"]

    # What is said of this version, language by language. What is new in it is taken by Apple
    # only when there was a version before: the first one has nothing to be new against.
    update = any(v["id"] != version_id for v in versions(app_id))
    there = {l["attributes"]["locale"]: l for l in need(*call(
        "GET", f"appStoreVersions/{version_id}/appStoreVersionLocalizations"), "version texts")["data"]}
    for locale, lang in config["locales"].items():
        attributes = {"description": text("description", lang), "keywords": text("keywords", lang),
                      "promotionalText": text("promo", lang), "supportUrl": config["supportUrl"],
                      "marketingUrl": config["marketingUrl"]}

        def send(attributes):
            if locale in there:
                one = there[locale]["id"]
                return soft(*call("PATCH", f"appStoreVersionLocalizations/{one}", {"data": {
                    "type": "appStoreVersionLocalizations", "id": one, "attributes": attributes}}), f"texts {locale}")
            return soft(*call("POST", "appStoreVersionLocalizations", {"data": {
                "type": "appStoreVersionLocalizations", "attributes": {"locale": locale, **attributes},
                "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}}}}), f"texts {locale}")

        news = text(NEWS, lang) if update else ""
        done = send({**attributes, "whatsNew": news}) if news else send(attributes)
        if done is None and news:
            # Refused with what is new in it: once more without, so that the rest is written.
            news = ""
            done = send(attributes)
        if done is not None:
            print(f"Description, keywords, promotional text, addresses ({locale}): written"
                  + (", with what is new" if news else ""))
            if update and not news:
                print(f"!! what is new ({locale}): NOT written"
                      + ("" if text(NEWS, lang) else f": there is no store/{NEWS}.{lang}.txt"))

    # What is said of the app: the subtitle and where the privacy policy is. The name is left as
    # it is where there is one: it was chosen making the app, and has to be free on the store.
    info = open_info(app_id)
    if not info:
        print("!! nothing about the app can be written now")
    else:
        there = {l["attributes"]["locale"]: l for l in need(*call(
            "GET", f"appInfos/{info['id']}/appInfoLocalizations"), "app info texts")["data"]}
        for locale, lang in config["locales"].items():
            attributes = {"subtitle": text("subtitle", lang), "privacyPolicyUrl": config["privacyPolicyUrl"]}
            if locale in there:
                one = there[locale]["id"]
                done = soft(*call("PATCH", f"appInfoLocalizations/{one}", {"data": {
                    "type": "appInfoLocalizations", "id": one, "attributes": attributes}}), f"subtitle {locale}")
            else:
                done = soft(*call("POST", "appInfoLocalizations", {"data": {
                    "type": "appInfoLocalizations", "attributes": {"locale": locale, "name": text("name", lang), **attributes},
                    "relationships": {"appInfo": {"data": {"type": "appInfos", "id": info["id"]}}}}}), f"subtitle {locale}")
            if done is not None:
                print(f"Subtitle and privacy policy address ({locale}): written")
        # The answers about what the app has in it, from which Apple reckons the age.
        answers = config.get("ageRating")
        age = call("GET", f"appInfos/{info['id']}/ageRatingDeclaration") if answers else (404, {})
        if age[0] < 300 and age[1].get("data"):
            one = age[1]["data"]["id"]
            if soft(*call("PATCH", f"ageRatingDeclarations/{one}", {"data": {
                    "type": "ageRatingDeclarations", "id": one, "attributes": answers}}), "age rating") is not None:
                print("Age rating answers: written (yes to " + ", ".join(sorted(k for k, v in answers.items() if v is True)) + ")")
        categories = {name: {"data": {"type": "appCategories", "id": config[name]}}
                      for name in ("primaryCategory", "secondaryCategory") if config.get(name)}
        if categories and soft(*call("PATCH", f"appInfos/{info['id']}", {"data": {
                "type": "appInfos", "id": info["id"], "relationships": categories}}), "categories") is not None:
            print("Categories: " + ", ".join(v["data"]["id"] for v in categories.values()))

    # The notes for who reviews. Who to reach is the same as for TestFlight, where it is not
    # written yet; the account to try is given by hand, and is never in these files.
    notes = text_file("review-notes.txt")
    detail = call("GET", f"appStoreVersions/{version_id}/appStoreReviewDetail")
    existing = (detail[1].get("data") or {}) if detail[0] < 300 else {}
    if existing:
        done = quiet(*call("PATCH", f"appStoreReviewDetails/{existing['id']}", {"data": {
            "type": "appStoreReviewDetails", "id": existing["id"], "attributes": {"notes": notes}}}), "notes for the review")
    else:
        attributes = {"notes": notes}
        beta = call("GET", f"apps/{app_id}/betaAppReviewDetail")
        if beta[0] < 300 and beta[1].get("data"):
            for key in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail"):
                if beta[1]["data"]["attributes"].get(key):
                    attributes[key] = beta[1]["data"]["attributes"][key]
        done = quiet(*call("POST", "appStoreReviewDetails", {"data": {
            "type": "appStoreReviewDetails", "attributes": attributes,
            "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}}}}), "notes for the review")
    if done is not None:
        print(f"Notes for the review: written ({len(notes)} characters)")
    print("Nothing was sent to review.")


# MARK: Pictures

def size_of(path):
    """Width and height of a PNG or JPEG, from its first bytes."""
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return struct.unpack(">II", data[16:24])
    if data[:2] == b"\xff\xd8":
        i = 2
        while i + 9 < len(data):
            if data[i] != 0xFF:
                i += 1
                continue
            marker = data[i + 1]
            if marker in (0xC0, 0xC1, 0xC2):
                height, width = struct.unpack(">HH", data[i + 5:i + 9])
                return width, height
            if marker in (0xD8, 0x01) or 0xD0 <= marker <= 0xD7:
                i += 2
                continue
            i += 2 + struct.unpack(">H", data[i + 2:i + 4])[0]
    return None


def pictures(lang):
    """The pictures of a language, in the order of their names."""
    folder = os.path.join(STORE, "screenshots", lang)
    if not os.path.isdir(folder):
        return []
    return [os.path.join(folder, name) for name in sorted(os.listdir(folder)) if name.lower().endswith((".png", ".jpg", ".jpeg"))]


def delivered(shots):
    """How many of these pictures Apple has taken in, and the states of the others."""
    states = [((s["attributes"].get("assetDeliveryState") or {}).get("state") or "UNKNOWN") for s in shots]
    return states.count("COMPLETE"), sorted({s for s in states if s != "COMPLETE"})


def settled(ids, tries=18, pause=10):
    """Apple looks at each picture after it is sent, and may refuse it then: waits for that, three
    minutes at most, and says how many it took and the states of the ones it did not."""
    shots = []
    for attempt in range(tries):
        shots = [need(*call("GET", f"appScreenshots/{one}"), "a picture")["data"] for one in ids]
        taken, other = delivered(shots)
        if taken == len(ids) or "FAILED" in other:
            break
        if attempt < tries - 1:
            time.sleep(pause)
    return delivered(shots)


def put(operation, data):
    request = urllib.request.Request(operation["url"], method=operation["method"],
                                     data=data[operation["offset"]:operation["offset"] + operation["length"]],
                                     headers={h["name"]: h["value"] for h in operation.get("requestHeaders") or []})
    with urllib.request.urlopen(request, timeout=300) as response:
        response.read()


def write_pictures(app):
    config = listing()
    version = open_version(app["id"])
    if not version:
        sys.exit("No version is being prepared: run store-texts first.")
    there = {l["attributes"]["locale"]: l for l in need(*call(
        "GET", f"appStoreVersions/{version['id']}/appStoreVersionLocalizations"), "version texts")["data"]}
    refused = False
    for locale, lang in config["locales"].items():
        if locale not in there:
            print(f"!! {locale}: no texts there yet, run store-texts first")
            continue
        slots = {}
        for path in pictures(lang):
            size = size_of(path)
            slot = SLOTS.get(tuple(size)) if size else None
            if not slot:
                sys.exit(f"{os.path.basename(path)}: {size} is not a size the App Store takes")
            slots.setdefault(slot, []).append(path)
        for slot, paths in slots.items():
            if len(paths) > 10:
                sys.exit(f"{locale} {slot}: {len(paths)} pictures, and the App Store takes 10")
        sets = {s["attributes"]["screenshotDisplayType"]: s for s in need(*call(
            "GET", query(f"appStoreVersionLocalizations/{there[locale]['id']}/appScreenshotSets", limit=50)), "pictures")["data"]}
        for slot, paths in slots.items():
            if slot in sets:
                set_id = sets[slot]["id"]
                old = need(*call("GET", query(f"appScreenshotSets/{set_id}/appScreenshots", limit=50)), "pictures")["data"]
                for shot in old:
                    need(*call("DELETE", f"appScreenshots/{shot['id']}"), "take a picture away")
            else:
                set_id = need(*call("POST", "appScreenshotSets", {"data": {
                    "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": slot},
                    "relationships": {"appStoreVersionLocalization": {"data": {
                        "type": "appStoreVersionLocalizations", "id": there[locale]["id"]}}}}}), "make the set")["data"]["id"]
            sent = []
            for path in paths:
                with open(path, "rb") as f:
                    data = f.read()
                shot = need(*call("POST", "appScreenshots", {"data": {
                    "type": "appScreenshots", "attributes": {"fileName": os.path.basename(path), "fileSize": len(data)},
                    "relationships": {"appScreenshotSet": {"data": {"type": "appScreenshotSets", "id": set_id}}}}}), "reserve a picture")["data"]
                for operation in shot["attributes"]["uploadOperations"]:
                    put(operation, data)
                need(*call("PATCH", f"appScreenshots/{shot['id']}", {"data": {
                    "type": "appScreenshots", "id": shot["id"],
                    "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()}}}), "finish a picture")
                sent.append(shot["id"])
            # Sent is not taken in: Apple looks at each one afterwards.
            taken, other = settled(sent)
            print(f"{locale} {slot}: {len(paths)} pictures sent, {taken} taken in" + (f"; the others: {', '.join(other)}" if other else ""))
            refused = refused or "FAILED" in other
    print("Nothing was sent to review.")
    if refused:
        sys.exit("App Store Connect refused some of the pictures: see above, and the page of the version there.")


def main():
    task = os.environ.get("TASK") or "store-check"
    app = app_with(listing()["bundle"])
    if not app:
        sys.exit("The app is not on App Store Connect.")
    if task == "store-check":
        check(app)
    elif task == "store-texts":
        write_texts(app)
    elif task == "store-screenshots":
        write_pictures(app)
    else:
        sys.exit(f"Unknown task: {task}")


if __name__ == "__main__":
    main()
