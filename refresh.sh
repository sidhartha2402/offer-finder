#!/usr/bin/env bash
# Run on your own always-on computer (cron every hour) if GitHub's servers get blocked.
cd "$(dirname "$0")"
python3 scraper/scrape.py auto
python3 scraper/scrape.py manual
git add app/assets/offers.json
git diff --cached --quiet || (git commit -m "Refresh offers" && git push)
