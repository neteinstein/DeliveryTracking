<div align="center">

<img src="docs/icon.png" width="128" height="128" alt="Delivery Hub app icon">

# Delivery Hub

**Every parcel you're waiting for, by the day it's expected.**

A small Mac menu bar app that lists your deliveries by expected day, each tagged with the shop it came from and the carrier that brings it, with the tracking number and the pickup PIN a click away.

[![Version 1.0.1](https://img.shields.io/badge/version-1.0.1-2563EB)](Support/Info.plist)
[![Build](https://github.com/neteinstein/DeliveryTracking/actions/workflows/build.yml/badge.svg)](https://github.com/neteinstein/DeliveryTracking/actions/workflows/build.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-111?logo=apple&logoColor=white)
[![License: Sustainable Use 1.0](https://img.shields.io/badge/license-Sustainable%20Use%201.0-8B5CF6)](LICENSE.md)
[![Donate](https://img.shields.io/badge/donate-%E2%99%A5-EC4899)](https://www.pedrovicente.pt/donate)

<img src="docs/screenshots/menu-light.webp" width="420" alt="The Delivery Hub menu: deliveries grouped under Overdue, Today, Tomorrow, This week and Later, each with its shop and carrier tags, its PIN and the carrier's last status">
<img src="docs/screenshots/menu-details-dark.webp" width="420" alt="A delivery opened in the menu: its tracking number and PIN with copy buttons, its notes, the carrier's last events and a link to the carrier's tracking page">

</div>

---

## What it does

- **Lists deliveries by expected day**: Overdue, Today, Tomorrow, This week, Later, No date yet, and the delivered ones folded away for a while. A delivery can have one day, a range of days, or none.
- **Tags each one twice**: where you bought it (Amazon, Temu, Worten, or a shop of your own) and who delivers it (CTT, GLS, Paack, DHL, or a carrier of your own), each in its own color.
- **Keeps the codes at hand**: the tracking number and the delivery or pickup PIN. The PIN is shown on the row, for when the courier is at the door; a click copies either.
- **Knows the carrier from the number**: paste a tracking number, or the tracking link from the shop's email, and the carrier is picked when the number's shape gives it away.
- **Opens the carrier's page**: one click from any delivery, on the carrier's own site.
- **Follows the status for you, if you want**: with a 17TRACK or Ship24 key of your own, each delivery shows the carrier's last word, the estimated day, and the carrier that delivers the last mile. Without one, everything else works by hand.
- **Reminds you**: the morning a delivery is expected, the morning after if it didn't come, and when a parcel is out for delivery or waiting at a pickup point.
- **Stays in the menu bar**: a parcel icon with what arrives today, how many are on the way, or the next expected day.

<div align="center">
<img src="docs/screenshots/menu-form-light.webp" width="420" alt="The form for a new delivery: name, tracking number with the carrier it looks like, carrier and shop pickers, the expected day with quick choices, the PIN and notes">
<img src="docs/screenshots/menu-bar-dark.webp" width="420" alt="The menu bar item in each of its four styles">
</div>

## How to install

Download [Delivery-Hub.dmg](https://github.com/neteinstein/DeliveryTracking/releases/latest/download/Delivery-Hub.dmg), open it and drag Delivery Hub into Applications. The app isn't signed by Apple, so the first time you open it macOS says it can't check it: click **Done**, then open System Settings › Privacy & Security and click **Open Anyway** next to Delivery Hub.

With [Homebrew](https://brew.sh/):

```bash
brew install neteinstein/tap/delivery-hub
```

From source (needs Xcode 16 or later):

```bash
git clone https://github.com/neteinstein/DeliveryTracking.git
cd DeliveryTracking
scripts/build-app.sh
open "build/Delivery Hub.app"
```

## Adding a delivery

Click the parcel in the menu bar, then **Add** (⌘N). Everything is optional except something to tell it apart: a name, a tracking number or a shop.

- **Tracking number**: type it, or paste the tracking link from an email and the number is taken out of it. Right-click the menu bar icon and choose **Add From Clipboard** to start from what you just copied.
- **Carrier**: picked for you when the number is unmistakable (a CTT `RR123456785PT`, a UPS `1Z…`); otherwise the likely ones are offered.
- **Expected**: a day, a range of days, or no date yet.
- **PIN**: the code for the courier or the locker.
- **Notes**: the pickup point, or anything else.

Click a delivery to open it: both codes with copy buttons, the carrier's last events, the link to its tracking page, and Edit, Delivered and Delete. Delivered parcels stay in the list for 14 days (Settings › General).

## Carriers

| | Carriers | Tracking page | Live status |
|---|---|---|---|
| **Portugal** | CTT, CTT Expresso (also DHL Parcel Portugal), DPD, GLS, Correos Express, MRW, NACEX, InPost, Paack, VASP Expresso | Yes | Yes. GLS and Paack need your postcode |
| | Ecoscooting | 17TRACK's page | Yes |
| **Worldwide** | DHL Express, UPS, FedEx, TNT, Amazon Logistics, CTT Express (Spain) | Yes | Yes |
| | DHL eCommerce | Yes | Yes, carrier detected by the tracking service |
| | SEUR | Yes | No, link only |
| **From China** (Temu, AliExpress, Shein) | Cainiao, YunExpress, 4PX, Yanwen | Yes | Yes |
| | J&T Express, CNE Express, SF Express | 17TRACK's page | Yes |
| **Anything else** | A carrier of your own, with or without a tracking link | Yours, or 17TRACK's page | Yes, carrier detected by the tracking service |

The Live status column is what 17TRACK follows. Ship24 works the carrier out by itself from the number and knows most of these, but Paack wasn't on its list of carriers when this was written.

Parcels from Temu, AliExpress and Shein usually reach Portugal with one carrier and are delivered by another (CTT, Paack, GLS, InPost or Ecoscooting). With live status on, the delivery shows the last-mile carrier once it's known.

Carriers change their sites. If a carrier's page stops opening the right parcel, put its new link in Settings › Carriers & shops instead of waiting for an update. The links for DHL, UPS, FedEx, TNT, SEUR, NACEX, Cainiao, YunExpress, 4PX and Yanwen couldn't be checked with a real parcel: [tell me](https://github.com/neteinstein/DeliveryTracking/issues) if one is wrong.

## Live status

Delivery Hub can ask a tracking service where each parcel is. It works with two, each through an account and an API key of your own, and you choose which in Settings › Live tracking:

| | Free allowance | Good to know |
|---|---|---|
| [17TRACK](https://www.17track.net/en/api) | Registrations given once and not renewed: 200 when this was written | Knows every carrier in the table above. Signing up for its API is a free-trial form that asks for a few details about a company |
| [Ship24](https://www.ship24.com/) | 10 parcels a month on its free plan when this was written, starting over every month | Works the carrier out by itself. Fewer of the Portuguese carriers than 17TRACK |

1. Create an account at the service and copy its API key. Ship24 shows it in its dashboard, under [Integrations › API keys](https://dashboard.ship24.com/integrations/api-keys); if it says the account has no plan yet, choose one there (the free one is enough).
2. In Settings › Live tracking, choose the service, paste the key and click **Save**. The key is checked, then kept in your keychain. Settings then shows how many parcels the account has left.

Each parcel followed uses one registration; checking its status afterwards is free. When they run out, the parcels already followed keep updating and new ones are tracked by hand until there are more: Ship24's come back with the new month, 17TRACK's when you add some to your account. Each delivery has its own switch, so you can spend them only on the parcels that matter.

You can save a key for both services. New parcels go to the one you chose, and to the other while the chosen one has none left. A parcel stays with the service that already follows it, so none is counted twice.

Statuses are checked every hour for a parcel that's out for delivery or expected today, every three hours in transit, and less often when there's no news.

## What leaves your Mac

- **Without a tracking key**: nothing, except the daily check for a new version (GitHub).
- **With one**: the tracking number of each delivery you follow, and the destination postcode for the carriers that need it, go to the tracking service that follows it (17TRACK or Ship24). Names, shops, PINs and notes never leave your Mac.
- Deliveries are kept in one file, `~/Library/Application Support/org.neteinstein.deliveryhub/deliveries.json`, readable only by your account. PINs are in it as plain text.
- Opening a carrier's page opens it in your browser, with the tracking number in the link.

<div align="center">
<img src="docs/screenshots/settings-tracking-light.webp" width="700" alt="Settings, Live tracking: the choice of service, its key, the registrations left and the three switches">

<img src="docs/screenshots/settings-tracking-ship24-light.webp" width="700" alt="Settings, Live tracking with Ship24 chosen: what its free plan allows, and where its key is pasted">
</div>

## Updates, feedback and logs

- **Updates**: Delivery Hub checks once a day for a new version. When there is one, an arrow appears in the menu's footer and Settings › General says how to update, or does it for you in Terminal.
- **Feedback**: Settings › About › **Send feedback or report a bug** opens a new [issue](https://github.com/neteinstein/DeliveryTracking/issues).
- **Debug logs**: Settings › About › **Enable debug logs** adds a Logs pane and sends the log with your feedback. Tracking numbers are shortened in it; PINs and the key are never logged. It's also saved in `~/Library/Logs/Delivery Hub`.
- **Donate**: Delivery Hub is free. If it saves you time, [a donation](https://www.pedrovicente.pt/donate) helps keep it going.

## Development

```bash
swift test                 # the logic, in DeliveryHubCore
scripts/build-app.sh       # build/Delivery Hub.app, ad-hoc signed
scripts/screenshots.sh     # the README's screenshots, from sample deliveries
```

To look at the app with sample deliveries, next to your own copy and without touching its data:

```bash
open -n --env DELIVERY_HUB_DEMO=1 "build/Delivery Hub.app"
```

More in [`AGENTS.md`](AGENTS.md).

## License

[Sustainable Use License 1.0](LICENSE.md). Made by [Pedro Vicente](https://pedrovicente.pt).
