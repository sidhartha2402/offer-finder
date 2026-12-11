# Movie Offer Finder (MVP)
Flutter Android app + Python scraper. Enter first 6-8 card digits or a UPI ID, see matching
BookMyShow/District offers, estimated savings, and T&Cs. No backend; offers ship as app/assets/offers.json.

## 1. Get the APK (no installs needed)
Push this folder to a GitHub repo -> Actions tab -> "Build APK" -> download artifact `offer-finder-apk`.
Or locally: install Flutter + Android SDK, run `./build_apk.sh`.
Install: copy the APK to the phone, allow "Install unknown apps", tap it.

## 2. Real bank detection (BIN data)
The app auto-detects the network (Visa/Mastercard/RuPay/Amex) from the digits. Bank and debit/credit need a BIN dataset.
Get a CSV with columns `bin,bank,type,network` (type = credit or debit), then:
`python scraper/scrape.py bins your.csv` and rebuild. Until then the user picks bank/type from dropdowns.

## 3. Offers
The bundled offers are SAMPLES (titles start with [SAMPLE]). Replace them with real ones, by hand or scraper:
1. `pip install -r requirements.txt && playwright install chromium`
2. Open a PUBLIC offers page, DevTools -> Inspect one offer card, put the URL and CSS selector in scraper/sources.json, set enabled true.
3. `python scraper/scrape.py scrape` -> review scraper/draft_offers.json, fix fields, add `valid_till`, set `"approved": true`.
4. `python scraper/scrape.py publish`, then rebuild the APK.
Scraper respects robots.txt and waits between pages. It never logs in or touches checkout.

## Live offers + camera scan (v2)
- Camera icon in the card box: on-device OCR, keeps only the first 8 digits, deletes the photo.
- `.github/workflows/scrape.yml` scrapes twice a day and commits app/assets/offers.json. The APK downloads that file
  from your GitHub repo on launch (repo must be PUBLIC), so offers update without rebuilding. Refresh button in the app bar.
- Scraped offers expire after 3 days if not seen again. Run locally: `python scraper/scrape.py auto`.
- District: set its public offers URL in scraper/sources.json and enabled=true.
