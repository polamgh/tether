# AzadiLink on the App Store

What to enter in App Store Connect and what to check before sending the app. AzadiLink is a fork of
[Tether](https://github.com/amirwmr/tether) (MIT): keep `LICENSE`, `NOTICE` and the app's *About and licences* page.

## Before the first upload

1. Test on two real iPhones (Nearby: add, text, call, one phone away and back) and on an iPhone with an Android phone.
   Simulators have no Bluetooth and no peer-to-peer Wi-Fi, so neither has been tested by the simulator runs.
2. In `ios/Config/Local.xcconfig` set `TETHER_TEAM_ID`. The bundle ID is `com.polamgh.ali.AzadiLink`.
3. Raise `CURRENT_PROJECT_VERSION` in `ios/project.yml` for every upload, then `cd ios && xcodegen generate`.
4. Xcode: *Product › Archive*, then *Distribute App › TestFlight*. Send it for review after a round of TestFlight.

## State

29 December 2026: the app record AzadiLink exists (Debugsy Inc.) and 1.0.0 (1) was uploaded for **internal** TestFlight
testing only. Such a build can't go to outside testers or to App Review: raise `CURRENT_PROJECT_VERSION`, publish the source
(next section) and upload again without *Internal Only* for that.

## Before anyone else gets the app: publish its source

Dictation contains tinyasr (GPL-3.0-or-later, with a permission for app stores), so every version given to other people,
in TestFlight or the App Store, needs its complete source in public: commit and push exactly that version to
<https://github.com/polamgh/tether> first and tag it. The app links there from *About › Source code*. To drop this duty, remove
`ios/Tether/Voice`, its buttons and the `Vendor/TinyASR` entries in `ios/project.yml`.

## Listing

| Field | English | فارسی |
|---|---|---|
| Name | AzadiLink | AzadiLink |
| Subtitle | Talk nearby without internet | گفت‌وگوی نزدیک، بدون اینترنت |
| Category | Social Networking (second: Utilities) | |
| Keywords | offline,chat,call,local,wifi,private,encrypted,travel,camping,messenger,persian,dictation | آفلاین,نزدیک,پیام,تماس,بدون اینترنت,رمزنگاری,سفر,کوه |
| Privacy policy | <https://github.com/polamgh/tether/blob/main/PRIVACY.md> (once this branch is merged) | |
| Support | <https://github.com/polamgh/tether/issues> | |

**Description (English)**

> Text and call the people around you with no internet, no server and no account.
>
> AzadiLink connects iPhones and iPads directly, over the same Wi-Fi or device to device. Add someone by scanning the
> code on their screen; from then on you find each other whenever you are close and both have the app open. On a plane,
> in the mountains, at a crowded concert or when the network is down.
>
> • Texts and voice calls between nearby devices
> • End-to-end encrypted; nothing passes through a server
> • Texts written while someone is away are delivered when you meet again
> • Only people you added with a code can reach you
> • Dictate messages in Persian or English, recognised on your device
> • No ads, analytics or tracking. Open source
>
> You can also link a second phone of your own over Bluetooth and use its calls and texts here. This part is optional
> and needs a free companion app on that phone.

**توضیح (فارسی)**

> بدون اینترنت، سرور و حساب کاربری به اطرافیانتان پیام بدهید و زنگ بزنید.
>
> آزادی‌لینک آیفون‌ها و آیپدها را مستقیم به هم وصل می‌کند، روی یک Wi-Fi یا دستگاه به دستگاه. با اسکن کد روی صفحهٔ
> دیگری او را اضافه کنید؛ بعد از آن هر وقت نزدیک هم باشید و برنامه در هر دو باز باشد، همدیگر را پیدا می‌کنید.
>
> • پیام و تماس صوتی بین دستگاه‌های نزدیک
> • رمزنگاری سرتاسری، بدون عبور از هیچ سرور
> • پیام‌هایی که در نبود کسی نوشته‌اید، در دیدار بعدی می‌رسند
> • فقط کسانی که با کد اضافه شده‌اند می‌توانند با شما تماس بگیرند
> • دیکتهٔ پیام به فارسی و انگلیسی، روی خود دستگاه
> • بدون تبلیغ، آمارگیری و ردیابی. متن‌باز

The listing does not name the other platform (guideline 2.3.10); screenshots should show Nearby first and not the
Android pairing screens.

## Notes for App Review

> AzadiLink works on its own: Nearby lets two iPhones/iPads text and call each other without internet.
> No account is needed.
>
> To test with two devices: open the app on both, tap Turn on Nearby, enter a name and allow the local network. On one
> tap "Show my code", on the other "Scan someone's code". Then open the person, send a text and tap the phone icon.
>
> To test with one device: Link tab › Try the demo. It opens every screen with made-up people, including a nearby
> friend who answers texts and calls. "Leave demo" at the top ends it.
>
> The Link tab is an optional extra for people who own a second phone; nothing in Nearby depends on it.
> Background modes: bluetooth-central keeps that phone's link, audio and voip carry its calls.
>
> Dictation (the microphone beside the message field) recognises speech on the device with the open-source library
> tinyasr; nothing is recorded or uploaded. Hold the button to choose the language.
>
> The app is a fork of the open-source project Tether, used under its MIT License (credited in Link › About and
> licences), with its own name, design and the Nearby feature.

## Privacy and encryption answers

- **App privacy:** *Data Not Collected*. Nothing reaches the developer. `PrivacyInfo.xcprivacy` says the same.
- **Export compliance:** the app uses encryption (P-256, HKDF, AES-GCM through CryptoKit). Whether it is exempt is a
  declaration only you can make; read Apple's questions in App Store Connect and answer them yourself. The key
  `ITSAppUsesNonExemptEncryption` is left out on purpose, so Apple asks at each upload.
- **Age rating:** answer that people can message each other. Only people added by scanning a code can do so.

## What may still be refused

| Guideline | Risk | What the app does about it |
|---|---|---|
| 4.2.3 needs another app | Medium: the Link tab does | Nearby works without it and comes first; Link is optional |
| 4.1 copycat | Medium: a fork | Own name, icon, wordmark, look and main feature; origin credited |
| 5.2.5 looks like Apple's apps | Low to medium | Own colours, bubbles, keys, avatars and ringtone |
| 1.2 user content | Low to medium | No public content or strangers; a person can be removed at any time |
| 2.5.4 background modes | Low | Used only by the link to the second phone, explained in the notes |

Nobody can promise approval. If it is refused, reply in App Store Connect with the notes above first.

## Icon, lion and wordmark

The icon was generated by the owner in Flow from AzadiTunnel's icon. The lion that looks out from behind the name is
AzadiTunnel's (`ios/Tether/Views/BrandViews.swift`), drawn with the system's 🦁 emoji. AzadiTunnel is GPLv3, but its only
contributor owns this fork too and may use that code here under MIT. The wordmark's
typeface is Grand Hotel (SIL Open Font License, included in the app's licences page).

Do not use the lion emoji in the icon or the screenshots' own artwork: Apple's emoji pictures are Apple's.

## Look

The screens follow AzadiTunnel: surface, glass cards, icon tiles, flag ribbon, lion (`ios/Tether/Views/Theme.swift`), so the
two apps read as one maker's work and not as copies of Apple's Phone and Messages (guideline 5.2.5). The app names no
sideloading tool and shows no signature date: it is meant for the App Store.

## Ringtone

`ios/Tether/Resources/Ringtone.m4a` is AzadiLink's own melody, written by `tools/make-ringtone.py`. Apple's ringtones
may not be shipped inside an app. Calls through the paired phone come in through CallKit and use the ringtone chosen in
iOS Settings.
