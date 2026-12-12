# Home Glance

Home Glance turns an Android phone into a fullscreen dashboard for broadband usage, internet speed, weather, and air quality. A Node.js service runs in Termux and serves the dashboard to the phone’s browser at `http://127.0.0.1:8787`. Router credentials and recorded history stay on the phone.

## Features

- **Broadband usage.** View today’s and this month’s totals, compare the latest 24 hours with the preceding 24 hours, and open six history views. Tap or drag across charts to inspect individual readings. Export daily usage to CSV from the history menu.
- **Download and upload speeds.** Each tile opens a 24-hour history graph. Scheduled tests use 15-minute intervals when the router collector is receiving fresh data and the phone’s Wi-Fi helper reports a connection. Tap either refresh button to run a combined test immediately.
- **Weather and air quality.** View current temperature, feels-like temperature, and a swipeable hourly weather strip. The AQI tile shows Open-Meteo’s modeled US AQI, its category, PM2.5, and the reading time. Both tiles check for updates about every five minutes while the dashboard is visible. [Open-Meteo weather](https://open-meteo.com/en/docs) · [Open-Meteo air quality](https://open-meteo.com/en/docs/air-quality-api)
- **Always-on display.** The layout fits on one screen in landscape fullscreen. Turn on **Screen on** in the menu to keep the display awake while the dashboard is visible in a supported browser.
- **OLED burn-in protection.** A pure-black background and small, periodic pixel shifts help reduce burn-in risk during long viewing sessions.
- **Android Wi-Fi signal.** The optional Android helper reads the signal level from the phone and confirms a Wi-Fi connection before speed tests. The browser dashboard runs through Termux.

## Screenshots

All screenshots show sample data.

### Main dashboard

The landscape overview brings together weather, air quality, live speed readings, and a comparison of the latest two 24-hour broadband usage windows.
![Home Glance landscape overview with weather, air quality, speeds, and Airtel usage](docs/screenshots/overview.png)

### Broadband usage history
Six cards show recorded totals for different time ranges. Tap any card to open its chart.
![Airtel usage history cards for today, past 30 days, this month, last month, this year, and all time](docs/screenshots/usage-history.png)

### Download speed history
The download tile opens a 24-hour line chart in Mbps. The upload tile has its own equivalent view.
![Download speed detail with a 24-hour line chart in Mbps](docs/screenshots/download-history.png)

## Prerequisites

- An Android phone with [Termux](https://github.com/termux/termux-app#installation) and a current browser. Firefox on Android was used to verify fullscreen and screen wake lock.
- A phone connected to the Wi-Fi of an Airtel **Nokia G-2425G-A** router. The quick start uses the standard local address and admin login for that setup.
- A computer with [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools) if you use Codex to deploy changes over USB.

## Install on Android

Open Termux and run the following commands for a fresh install.

```sh
pkg install -y git
cd ~
git clone https://github.com/rohitbaviskar/home-glance.git
cd home-glance
bash install.sh
```

Once the repo is on your phone, **`bash install.sh`** is all you need to set up and open Home Glance. It installs the missing packages and uses `192.168.1.1` with the Airtel Nokia default login `admin` / `admin` on the first run. Subsequent runs reuse the saved settings. Usage appears after the collector receives enough router readings.

### Open the dashboard

Home Glance opens in the phone’s browser at `http://127.0.0.1:8787/`. On the opening screen, tap **Set location** in the Weather tile to add your city for weather and AQI.

![Home Glance opening screen in portrait with the Set location button visible in the Weather tile](docs/screenshots/first-launch.png)

### Switch to fullscreen

Tap **☰** in the top left and choose **Fullscreen** for the landscape view. The **Keep screen on** button is in the same menu.

![Home Glance menu expanded with Fullscreen and Keep screen on visible](docs/screenshots/fullscreen-menu.png)

Allow Termux to run in the background in Android’s battery settings if you want collection to continue with the browser closed.

If you changed the router address or password, or want to enter your subscribed broadband speed, run **`bash install.sh --configure`** from the repo. The installer saves the router login in a Termux-private config file in plaintext. Keep that file out of Git and screenshots.

The installer registers a boot script. To start the service after reboot, install [Termux:Boot](https://github.com/termux/termux-boot) from the same distribution source as Termux, then open it once. You can also start the service directly in Termux.

```sh
nohup bash "$HOME/airtel-dashboard/start.sh" >> "$HOME/airtel-dashboard/service.log" 2>&1 </dev/null &
```

If the tiles stop updating, check the service log in Termux.

```sh
tail -n 30 "$HOME/airtel-dashboard/service.log"
```

## How usage and speed are measured

Home Glance builds on **[abgoyal/airtel_gpon_usage_monitor](https://github.com/abgoyal/airtel_gpon_usage_monitor)**. The installer fetches the original collector at a pinned revision for a fresh install and applies its compatibility changes on the phone. The original collector source and the generated runtime are fetched or built during installation. The upstream README licenses the author’s own code under MIT and refers third-party portions to their original licenses. [Upstream license statement](https://github.com/abgoyal/airtel_gpon_usage_monitor#license)

1. The collector signs in to the router’s local web interface using the configured admin login and reads its sent and received Ethernet byte counters from the statistics page.
2. It polls about every 15 seconds or more often on faster plans. It calculates the change between readings and logs usable samples with timestamps. The router’s 32-bit counters can wrap or reset. Long gaps and implausible transfers may be excluded.
3. The Node.js service aggregates those samples into hourly and daily totals in India Standard Time. These are estimates based on the counters exposed by the router. Coverage can vary with firmware, and the totals may differ from the ISP’s billing meter.

Speed testing is separate from reading router counters. The phone times actual downloads and uploads to Cloudflare while it is connected to Wi-Fi. A test uses up to **96 MB combined**, with smaller transfers on slower connections. Tests add to the broadband usage recorded by the router. The result measures the path from this phone over Wi-Fi to Cloudflare. [Cloudflare speed-test endpoints](https://github.com/cloudflare/speedtest#api-reference)

## Add a tile with Codex over USB

1. Clone this repo on the computer and open the local folder in [Codex](https://learn.chatgpt.com/docs/app). Install [Android Platform-Tools](https://developer.android.com/tools/releases/platform-tools) so Codex can run `adb` from the project.
2. Enable **Developer options → USB debugging** on the Android phone. Plug it in with a USB data cable, unlock it, and accept the computer’s RSA prompt. Ask Codex to check the connection with `adb devices`. If it shows `unauthorized`, accept the prompt on the phone. [Android USB debugging guide](https://developer.android.com/tools/adb)
3. Describe the tile and its data source. Tell Codex where it should fit on the screen, how often to refresh it, and what it should show if data is missing.

   > Add a battery tile to Home Glance. Show the battery percentage and charging state. Keep the dashboard to one screen in landscape and preserve the current tiles and history. Build the installer, transfer it to my USB-connected phone, run it in Termux, and verify the tile in Firefox.

4. Review the changes in Codex. With the phone authorized, Codex can build the installer on the computer, transfer it over USB, open Termux, and run it there. If Termux needs storage access, Codex can start `termux-setup-storage` and you can approve the Android prompt. This lets the installer access the existing dashboard and its history. Codex can then open Firefox and verify the updated tile. You may need to unlock the phone or approve an Android or Codex permission prompt.

## Project files

| Path | Purpose |
| --- | --- |
| [dashboard/overview.html](dashboard/overview.html) | Dashboard markup, styling, tile rendering, and charts |
| [scripts/install-collector.sh](scripts/install-collector.sh) | Termux setup, router collector adapter, and base server |
| [scripts/lib/](scripts/lib/) | Dashboard installer and local API additions, including speed tests |
| [android/](android/) | Android Wi-Fi companion source |
| [docs/screenshots/](docs/screenshots/) | README screenshots with sample data |

## Optional Android Wi-Fi helper

The dashboard, router usage, weather, and AQI run through Termux and the browser. Android signal bars and Wi-Fi-verified speed tests use a small companion because the browser cannot read Android’s signal level directly. It has no dashboard screen of its own. If it’s already installed on your phone, keep using it with the web dashboard.

Install the [prebuilt Wi-Fi helper APK](downloads/home-glance-wifi.apk) on Android 11 or newer. To build from [the Android source](android/), use JDK 21, SDK Platform 35, and Android Build-Tools 36.0.0 on the computer. Set `ANDROID_HOME` to the SDK path and use an authorized USB connection.

```sh
bash scripts/build-wifi-apk.sh
adb install -r dist/home-glance-wifi.apk
```

The build generates a local development APK and keeps its signing key outside Git. Android requires the same signing key to update an installed helper in place.

## License

Home Glance is available under the [MIT License](LICENSE). The [original collector](https://github.com/abgoyal/airtel_gpon_usage_monitor) and its dependencies retain their own licensing terms.
