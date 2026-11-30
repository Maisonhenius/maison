"""Maison Henius — publish Journal stories to the brand's Instagram and Facebook Page.

Uses Meta's Graph API with a Facebook *Page* access token ("Facebook Login for Business"
path: host graph.facebook.com). Instagram posting is two steps: create a media container
from a public JPEG, then publish it. Facebook gets a link post (Meta draws the preview
card from the story's Open Graph tags).

Pure standard library (urllib) so it needs no extra package and can be tested offline:
every network call goes through `_http`, which tests replace.
"""
from __future__ import annotations

import json
import time
import urllib.error
import urllib.parse
import urllib.request

GRAPH = "https://graph.facebook.com/v25.0"
TIMEOUT = 25


class SocialError(Exception):
    """A problem worth showing to the owner, in plain words."""


def _http(method: str, url: str, params: dict) -> dict:
    data = None
    if method == "GET":
        url = url + ("&" if "?" in url else "?") + urllib.parse.urlencode(params)
    else:
        data = urllib.parse.urlencode(params).encode()
    req = urllib.request.Request(url, data=data, method=method)
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        try:
            return json.loads(e.read() or b"{}")
        except ValueError:
            return {"error": {"message": f"HTTP {e.code}"}}
    except (urllib.error.URLError, TimeoutError) as e:
        raise SocialError("Facebook could not be reached. Please try again in a minute.") from e


def friendly(err: dict) -> str:
    """Turn a Graph API error into a sentence the owner can act on."""
    code = err.get("code")
    sub = err.get("error_subcode")
    msg = (err.get("error_user_msg") or err.get("message") or "Unknown error").strip()
    if code == 190 or sub in (458, 460, 463, 467):
        return "The connection to Facebook has expired or was removed. Reconnect it in Admin → Social accounts."
    if code in (10, 200, 3) or "permission" in msg.lower():
        return ("A permission is missing. Reconnect in Admin → Social accounts and allow every permission "
                "Facebook asks for (pages and Instagram). Details: " + msg)
    if code in (4, 17, 32, 613) or sub == 2207042:
        return "Instagram or Facebook is limiting posts right now. Please try again in an hour."
    if code == 9004 or sub in (2207052, 2207026) or "media" in msg.lower() and "download" in msg.lower():
        return "Instagram could not download the picture. Make sure the story has a main picture, then try again."
    if code == 368:
        return "Facebook temporarily blocked this action. Please wait and try again later."
    return msg


def graph(method: str, path: str, token: str, **params) -> dict:
    res = _http(method, f"{GRAPH}/{path.lstrip('/')}", {**params, "access_token": token})
    if isinstance(res, dict) and res.get("error"):
        raise SocialError(friendly(res["error"]))
    return res


def _pick_page(pages: list) -> dict:
    """With several Pages, prefer the one linked to an Instagram account, then 'Maison Henius'."""
    if not pages:
        raise SocialError("This Facebook account manages no Page. Create the Maison Henius Page first, "
                          "or sign in to Facebook with the account that manages it.")
    def score(p):
        return (bool(p.get("instagram_business_account")), "henius" in (p.get("name") or "").lower())
    return sorted(pages, key=score, reverse=True)[0]


def connect(token: str) -> dict:
    """Accepts the token the owner pasted (a user token from Graph API Explorer, ideally
    extended, or a Page token). Returns what to store: the Page, its token and Instagram."""
    token = (token or "").strip()
    if len(token) < 30 or " " in token:
        raise SocialError("This doesn't look like a token. Copy the whole long code and paste it again.")
    fields = "id,name,access_token,instagram_business_account{id,username}"
    try:   # A user token: list the Pages it manages, each with its own non-expiring token.
        pages = graph("GET", "me/accounts", token, fields=fields).get("data") or []
        page = _pick_page(pages)
    except SocialError as e:
        if "nonexisting field" not in str(e).lower():
            raise
        # A Page token: /me is the Page itself.
        page = graph("GET", "me", token, fields="id,name,instagram_business_account{id,username}")
        page["access_token"] = token
    ig = page.get("instagram_business_account") or {}
    if not ig.get("id"):
        raise SocialError(f"The Page “{page.get('name')}” has no Instagram Business account connected. "
                          "In Instagram, go to Edit profile → Page and connect it, then try again.")
    return {"page_id": page["id"], "page_name": page.get("name") or "", "page_token": page["access_token"],
            "ig_user_id": ig["id"], "ig_username": ig.get("username") or ""}


def check(acct: dict) -> dict:
    """Is the stored connection still working? Returns the live Instagram username."""
    info = graph("GET", acct["ig_user_id"], acct["page_token"], fields="username")
    return {"ig_username": info.get("username") or acct.get("ig_username") or ""}


def post_instagram(acct: dict, image_url: str, caption: str, *, wait=time.sleep) -> dict:
    """Image post on Instagram. Returns {'id', 'permalink'}."""
    if not image_url.lower().split("?")[0].endswith((".jpg", ".jpeg")):
        raise SocialError("Instagram needs a JPEG picture.")
    if len(caption) > 2200:
        raise SocialError("The Instagram caption is longer than 2,200 characters.")
    if caption.count("#") > 30:
        raise SocialError("Instagram allows at most 30 hashtags.")
    ig, token = acct["ig_user_id"], acct["page_token"]
    container = graph("POST", f"{ig}/media", token, image_url=image_url, caption=caption)["id"]
    for attempt in range(6):            # usually ready at once; give it up to ~30 s
        try:
            media = graph("POST", f"{ig}/media_publish", token, creation_id=container)
            break
        except SocialError as e:
            if attempt == 5 or "not ready" not in str(e).lower() and "not available" not in str(e).lower():
                raise
            status = graph("GET", container, token, fields="status_code").get("status_code")
            if status == "ERROR":
                raise SocialError("Instagram could not process the picture. Try again, or use a different main picture.")
            wait(5)
    link = ""
    try:
        link = graph("GET", media["id"], token, fields="permalink").get("permalink") or ""
    except SocialError:
        pass
    return {"id": media["id"], "permalink": link}


def post_facebook(acct: dict, message: str, link: str) -> dict:
    """Link post on the Facebook Page. Returns {'id', 'permalink'}."""
    token = acct["page_token"]
    res = graph("POST", f"{acct['page_id']}/feed", token, message=message, link=link)
    url = ""
    try:
        url = graph("GET", res["id"], token, fields="permalink_url").get("permalink_url") or ""
    except SocialError:
        pass
    return {"id": res["id"], "permalink": url or f"https://www.facebook.com/{res['id']}"}
