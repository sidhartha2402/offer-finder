"""Offer pipeline.
  python scraper/scrape.py scrape            -> scraper/draft_offers.json (needs review)
  python scraper/scrape.py publish           -> merges entries you set "approved": true into the app
  python scraper/scrape.py bins file.csv     -> app/assets/bins.json (columns: bin,bank,type,network)
"""
import csv, json, re, sys, time, datetime, pathlib, urllib.robotparser
from urllib.parse import urlparse

ROOT = pathlib.Path(__file__).resolve().parent.parent
DRAFT = ROOT / "scraper" / "draft_offers.json"
OFFERS = ROOT / "app" / "assets" / "offers.json"
BINS = ROOT / "app" / "assets" / "bins.json"
BANKS = ["HDFC", "ICICI", "SBI", "Axis", "Kotak", "IndusInd", "Yes Bank", "IDFC", "Bank of Baroda",
         "PNB", "RBL", "AU", "Federal", "Canara", "American Express"]
UPI_APPS = ["PhonePe", "Google Pay", "Paytm", "Amazon Pay", "BHIM"]
RUPEE = r"(?:₹|Rs\.?|INR)\s*"


def parse_offer(text, platform, url=""):
    t = " ".join(text.split())
    o = {"platform": platform, "title": t[:120], "terms": t, "source_url": url, "approved": False,
         "card_type": "any", "bank": next((b for b in BANKS if re.search(r"\b" + re.escape(b), t, re.I)), None),
         "upi_app": next((a for a in UPI_APPS if a.lower() in t.lower()), None)}
    if re.search(r"credit", t, re.I) and not re.search(r"debit", t, re.I): o["card_type"] = "credit"
    if re.search(r"debit", t, re.I) and not re.search(r"credit", t, re.I): o["card_type"] = "debit"
    pct = re.search(r"(\d+(?:\.\d+)?)\s*%", t)
    flat = re.search(RUPEE + r"(\d[\d,]*)\s*(?:off|discount|cashback)", t, re.I)
    if pct: o["discount_type"], o["value"] = "percent", float(pct.group(1))
    elif flat: o["discount_type"], o["value"] = "flat", float(flat.group(1).replace(",", ""))
    mx = re.search(r"up\s*to\s*" + RUPEE + r"(\d[\d,]*)", t, re.I)
    if mx: o["max_discount"] = float(mx.group(1).replace(",", ""))
    mn = re.search(r"min(?:imum)?[^\d₹]{0,25}" + RUPEE + r"?(\d[\d,]*)", t, re.I)
    if mn: o["min_amount"] = float(mn.group(1).replace(",", ""))
    return o


def scrape():
    from playwright.sync_api import sync_playwright
    cfg = json.loads((pathlib.Path(__file__).parent / "sources.json").read_text())
    out = []
    with sync_playwright() as p:
        br = p.chromium.launch(headless=True)
        for s in cfg["sources"]:
            if not s.get("enabled"): continue
            u = urlparse(s["url"])
            rp = urllib.robotparser.RobotFileParser(f"{u.scheme}://{u.netloc}/robots.txt")
            try: rp.read()
            except Exception: pass
            if not rp.can_fetch("*", s["url"]):
                print("robots.txt disallows", s["url"], "- skipped"); continue
            page = br.new_page()
            page.goto(s["url"], wait_until="networkidle")
            page.wait_for_selector(s["card_selector"], timeout=15000)
            for c in page.query_selector_all(s["card_selector"]):
                out.append(parse_offer(c.inner_text(), s["platform"], s["url"]))
            page.close(); time.sleep(cfg.get("delay_seconds", 5))
        br.close()
    DRAFT.write_text(json.dumps(out, indent=2, ensure_ascii=False))
    print(f"{len(out)} draft offers -> {DRAFT}. Review, fix, add valid_till, set approved:true, then run publish.")


def publish():
    data = json.loads(OFFERS.read_text())
    have = {(o["platform"], o["title"]) for o in data["offers"]}
    today = datetime.date.today().isoformat()
    added = 0
    for d in json.loads(DRAFT.read_text()):
        ok = d.get("approved") and d.get("value") and d.get("valid_till") and (d.get("bank") or d.get("upi_app") or d.get("network"))
        if not ok or (d["platform"], d["title"]) in have: continue
        d.pop("approved"); d["last_verified"] = today
        data["offers"].append(d); added += 1
    data["updated"] = today
    OFFERS.write_text(json.dumps(data, indent=2, ensure_ascii=False))
    print(f"published {added} offers")


def bins(csv_path):
    out = {}
    for r in csv.DictReader(open(csv_path, encoding="utf-8")):
        out[r["bin"].strip()] = {"bank": r["bank"].strip(), "type": r["type"].strip().lower(), "network": r.get("network", "").strip() or None}
    BINS.write_text(json.dumps(out)); print(len(out), "BINs ->", BINS)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    {"scrape": scrape, "publish": publish}.get(cmd, lambda: bins(sys.argv[2]) if cmd == "bins" else print(__doc__))()
