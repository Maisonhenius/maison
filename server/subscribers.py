"""Maison Henius — Journal email subscribers: pure helpers (no database, no web).

Statuses: pending (asked, not yet confirmed) -> subscribed (clicked the confirmation link)
-> unsubscribed (withdrew). A row is never deleted on unsubscribe: it keeps the proof of
consent and of the withdrawal. Only the owner's "Delete" in the admin erases a person.
"""
from __future__ import annotations

import hashlib
import hmac
import re
from datetime import datetime, timedelta, timezone
from urllib.parse import quote

EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]{2,}$")
STATUSES = ("pending", "subscribed", "unsubscribed")
SOURCES = ("journal", "signup", "checkout", "admin")

# The exact words each person agreed to (stored with their row as proof of consent).
CONSENT = {
    "journal": "Subscribed on the Journal: receive new stories and news from Maison Henius by email. Unsubscribe at any time.",
    "signup": "Ticked at sign-up: send me stories and news from Maison Henius. Unsubscribe at any time.",
    "checkout": "Ticked at checkout: send me stories and news from Maison Henius. Unsubscribe at any time.",
    "admin": "Added by Maison Henius and confirmed by the person through the confirmation email.",
}

# Don't send a second confirmation email to the same address within this time.
CONFIRM_RESEND_AFTER = timedelta(minutes=10)


def normalize_email(email) -> str:
    """Lowercase + trimmed, or '' if it isn't a usable address."""
    e = str(email or "").strip().lower()
    if not e or len(e) > 320 or not EMAIL_RE.match(e):
        return ""
    return e


def sign(secret: str, email: str, purpose: str) -> str:
    """Key for a personal link (confirm / unsubscribe). Changing the secret voids old links."""
    msg = f"sub:{purpose}:{normalize_email(email)}".encode()
    return hmac.new((secret or "maison").encode(), msg, hashlib.sha256).hexdigest()[:32]


def check(secret: str, email: str, purpose: str, key: str) -> bool:
    e = normalize_email(email)
    return bool(e and key) and hmac.compare_digest(sign(secret, e, purpose), str(key))


def link(site: str, path: str, secret: str, email: str, purpose: str) -> str:
    e = normalize_email(email)
    return f"{site}{path}?e={quote(e)}&k={sign(secret, e, purpose)}"


def plan(existing: dict | None, *, verified: bool, now: datetime | None = None) -> tuple[str, bool]:
    """What to do when someone asks to subscribe.

    Returns (new_status, send_confirmation_email).
    - Already subscribed: nothing changes, no email.
    - `verified` (the address is already proven, e.g. a customer who verified it): subscribed.
    - Otherwise pending + confirmation email, at most once per CONFIRM_RESEND_AFTER.
    """
    now = now or datetime.now(timezone.utc)
    status = (existing or {}).get("status")
    if status == "subscribed":
        return "subscribed", False
    if verified:
        return "subscribed", False
    sent = parse_dt((existing or {}).get("confirm_sent_at"))
    if status == "pending" and sent and now - sent < CONFIRM_RESEND_AFTER:
        return "pending", False
    return "pending", True


def parse_dt(value):
    if not value:
        return None
    if isinstance(value, datetime):
        return value if value.tzinfo else value.replace(tzinfo=timezone.utc)
    try:
        d = datetime.fromisoformat(str(value).replace("Z", "+00:00"))
    except ValueError:
        return None
    return d if d.tzinfo else d.replace(tzinfo=timezone.utc)


def read_url(site: str, slug: str) -> str:
    """Story link in the email, tagged so visits from the newsletter show up in analytics."""
    return f"{site}/journal/{slug}?utm_source=newsletter&utm_medium=email&utm_campaign={quote(slug)}"


def csv_rows(rows: list) -> str:
    """Subscribers as CSV (email, name, status, source, dates). Formula-safe for spreadsheets."""
    def cell(v):
        s = "" if v is None else str(v)
        if s[:1] in ("=", "+", "-", "@"):
            s = "'" + s
        return '"' + s.replace('"', '""') + '"'
    head = ["email", "name", "status", "source", "subscribed_on", "confirmed_on", "unsubscribed_on"]
    out = [",".join(head)]
    for r in rows:
        out.append(",".join(cell(x) for x in (
            r.get("email"), r.get("name"), r.get("status"), r.get("source"),
            (r.get("created_at") or "")[:10], (r.get("confirmed_at") or "")[:10], (r.get("unsubscribed_at") or "")[:10])))
    return "\n".join(out) + "\n"
