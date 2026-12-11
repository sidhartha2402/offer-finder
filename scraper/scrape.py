"""Offer pipeline.
  python scraper/scrape.py scrape            -> scraper/draft_offers.json (needs review)
  python scraper/scrape.py auto              -> scrape + publish live (used by the scheduled job)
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
         "upi_app": next((a for a in UPI_APPS if a.lower() in t.lower()), None),
         "network": next((n for n in ["RuPay", "Visa", "Mastercard", "Amex"] if n.lower() in t.lower()), None)}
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


FIND_JS = """() => {
  const re = /(\\d+\\s*%|(?:₹|Rs\\.?)\\s*\\d)/i;
  const els = [...document.querySelectorAll('body *')].filter(e => {
    const t = (e.innerText || '').trim();
    return t.length >= 25 && t.length <= 700 && re.test(t);
  });
  const leaf = els.filter(e => !els.some(o => o !== e && e.contains(o)));
  const out = leaf.map(e => {
    let n = e;
    while (n.parentElement && n.parentElement.innerText.length <= 400 &&
           leaf.filter(l => n.parentElement.contains(l)).length === 1) n = n.parentElement;
    return n.innerText.trim();
  });
  return [...new Set(out)];
}"""


def run_scrape():
    from playwright.sync_api import sync_playwright
    cfg = json.loads((pathlib.Path(__file__).parent / "sources.json").read_text())
    out = []
    with sync_playwright() as p:
        br = p.chromium.launch(headless=True)
        for s in cfg["sources"]:
            if not s.get("enabled") or s["url"].startswith("PASTE"): continue
            try:
                u = urlparse(s["url"])
                rp = urllib.robotparser.RobotFileParser(f"{u.scheme}://{u.netloc}/robots.txt")
                try: rp.read()
                except Exception: pass
                if not rp.can_fetch("*", s["url"]):
                    print("robots.txt disallows", s["url"], "- skipped"); continue
                page = br.new_page()
                page.goto(s["url"], wait_until="networkidle", timeout=45000)
                for _ in range(4):
                    page.mouse.wheel(0, 2500); page.wait_for_timeout(800)
                sel = s.get("card_selector", "")
                if sel and not sel.startswith("PASTE"):
                    texts = [c.inner_text() for c in page.query_selector_all(sel)]
                else:
                    texts = page.evaluate(FIND_JS)
                print(s["platform"], ":", len(texts), "offer blocks")
                out += [parse_offer(t, s["platform"], s["url"]) for t in texts]
                page.close(); time.sleep(cfg.get("delay_seconds", 5))
            except Exception as e:
                print("failed", s["platform"], e)
        br.close()
    return out


def scrape():
    out = run_scrape()
    DRAFT.write_text(json.dumps(out, indent=2, ensure_ascii=False))
    print(f"{len(out)} draft offers -> {DRAFT}. Review, add valid_till, set approved:true, then run publish.")


def auto():
    """Unattended refresh: scraped offers go live, and expire after 3 days if not seen again."""
    found = [o for o in run_scrape() if o.get("value") and (o.get("bank") or o.get("upi_app") or o.get("network"))]
    if not found:
        print("No usable offers found; keeping previous offers."); return
    data = json.loads(OFFERS.read_text())
    today = datetime.date.today()
    keep = [o for o in data["offers"] if not o.get("auto") and not o["title"].startswith("[SAMPLE]")]
    seen = set()
    for o in found:
        key = (o["platform"], o["title"])
        if key in seen: continue
        seen.add(key); o.pop("approved", None)
        o.update(auto=True, last_verified=today.isoformat(), valid_till=(today + datetime.timedelta(days=3)).isoformat())
        keep.append(o)
    data["offers"], data["updated"] = keep, today.isoformat()
    OFFERS.write_text(json.dumps(data, indent=2, ensure_ascii=False))
    print(len(seen), "live offers written")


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


BANK_MAP = [("HDFC", "HDFC"), ("ICICI", "ICICI"), ("STATE BANK", "SBI"), ("SBI", "SBI"), ("AXIS", "Axis"),
            ("KOTAK", "Kotak"), ("INDUSIND", "IndusInd"), ("YES BANK", "Yes Bank"), ("IDFC", "IDFC"),
            ("BANK OF BARODA", "Bank of Baroda"), ("PUNJAB NATIONAL", "PNB"), ("RBL", "RBL"), ("AU SMALL", "AU"),
            ("FEDERAL", "Federal"), ("CANARA", "Canara"), ("AMERICAN EXPRESS", "American Express")]
NETS = {"VISA": "Visa", "MASTERCARD": "Mastercard", "RUPAY": "RuPay", "AMERICAN EXPRESS": "Amex", "MAESTRO": "Mastercard"}


def norm_bank(name):
    u = (name or "").upper()
    for k, v in BANK_MAP:
        if k in u: return v
    return (name or "").split(",")[0].title().strip()


def bins(csv_path):
    """Accepts bin,bank,type,network CSV, or the iannuttall/binlist-data CSV (keeps India only)."""
    out = {}
    for r in csv.DictReader(open(csv_path, encoding="utf-8", errors="ignore")):
        if "alpha_2" in r:
            if r["alpha_2"] != "IN" or not r["issuer"].strip() or r["type"].lower() not in ("credit", "debit"): continue
            out[r["bin"].strip()] = {"bank": norm_bank(r["issuer"]), "type": r["type"].lower(), "network": NETS.get(r["brand"].upper())}
        else:
            out[r["bin"].strip()] = {"bank": r["bank"].strip(), "type": r["type"].strip().lower(), "network": r.get("network", "").strip() or None}
    BINS.write_text(json.dumps(out, separators=(",", ":"))); print(len(out), "BINs ->", BINS)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    {"scrape": scrape, "publish": publish, "auto": auto}.get(cmd, lambda: bins(sys.argv[2]) if cmd == "bins" else print(__doc__))()
