/* Maison Henius — Journal "Share" tools for the article editor (admin only).
 *
 *  1. Social kit: on-brand pictures drawn in the browser (canvas) from the article's
 *     picture + title, one per platform size, to download or to use as the share picture.
 *  2. Captions per platform (saved with the article as JSON in `social_captions`).
 *
 * The editor (templates/admin/journal_form.html) calls MHJournalShare.init(opts).
 * Nothing here talks to a social network: posting and emails live in the editor's
 * "Share this story" section, which uses kit.jpeg('instagram') for the picture.
 */
(function () {
  'use strict';

  var INK = '#0a0a08', GOLD = '#e9db90', IVORY = '#faf9f6';
  var SITE = 'https://www.maisonhenius.com';
  var LOGO = '/static/assets/images/logo-crest-gold.webp';

  // Each format: canvas size + safe zones (top/bottom areas the app covers with its own buttons).
  var FORMATS = [
    { id: 'instagram', label: 'Instagram post', ratio: '4:5', w: 1080, h: 1350, top: 0.06, bottom: 0.07,
      use: 'Instagram feed, Facebook' },
    { id: 'story', label: 'Story / Reel cover', ratio: '9:16', w: 1080, h: 1920, top: 0.13, bottom: 0.2,
      use: 'Instagram and Facebook stories, TikTok' },
    { id: 'square', label: 'Square', ratio: '1:1', w: 1080, h: 1080, top: 0.06, bottom: 0.07,
      use: 'Facebook, LinkedIn, TikTok photo' },
    { id: 'pinterest', label: 'Pinterest pin', ratio: '2:3', w: 1000, h: 1500, top: 0.06, bottom: 0.07,
      use: 'Pinterest' },
    { id: 'link', label: 'Link preview', ratio: '1.91:1', w: 1200, h: 630, top: 0.07, bottom: 0.1,
      use: 'WhatsApp, Facebook, LinkedIn and X previews' }
  ];

  // Caption limits per platform (characters). X counts every link as 23.
  var PLATFORMS = [
    { id: 'facebook', label: 'Facebook', max: 2000, hint: 'A link post: the preview card shows the picture.' },
    { id: 'linkedin', label: 'LinkedIn', max: 3000, hint: 'A little more formal. Paste with the story link.' },
    { id: 'x', label: 'X (Twitter)', max: 280, hint: 'Up to 280 characters; the link counts as 23.' },
    { id: 'pinterest_title', label: 'Pinterest title', max: 100, hint: 'Shown in bold on the pin.' },
    { id: 'pinterest', label: 'Pinterest description', max: 500, hint: 'Use keywords people search for.' },
    { id: 'tiktok', label: 'TikTok', max: 2200, hint: 'Short hook, then hashtags. Pin a comment with the link.' },
    { id: 'whatsapp', label: 'WhatsApp message', max: 1000, hint: 'For clients and boutique partners.' }
  ];

  function plain(md) {
    return String(md || '')
      .replace(/!\[[^\]]*\]\([^)]*\)/g, ' ')
      .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
      .replace(/^#{1,6}\s+/gm, '').replace(/^>\s?/gm, '').replace(/^[-*]\s+|^\d+\.\s+/gm, '')
      .replace(/\*\*|__|\*|_/g, '').replace(/\s+/g, ' ').trim();
  }
  function sentences(text, n) {
    return (text.match(/[^.!?]+[.!?]+/g) || [text]).slice(0, n).join(' ').trim();
  }
  function hashtag(s) {
    return String(s || '').replace(/(^|\s)(\w)/g, function (m, sp, c) { return c.toUpperCase(); })
      .replace(/[^A-Za-z0-9]/g, '');
  }
  function xLength(text) { // X shortens every link to 23 characters
    return text.replace(/https?:\/\/\S+/g, 'x'.repeat(23)).length;
  }
  function cut(text, max) {
    if (text.length <= max) return text;
    var t = text.slice(0, max - 1);
    var sp = t.lastIndexOf(' ');
    return (sp > max * 0.6 ? t.slice(0, sp) : t).replace(/[\s,;:.]+$/, '') + '…';
  }

  /* ── Captions ─────────────────────────────────────────────────────────── */
  function suggest(d) {
    var link = SITE + '/journal/' + (d.slug || '');
    var body = plain(d.body);
    var teaser = d.excerpt || sentences(body, 2);
    var hook = sentences(body, 1) || d.excerpt || d.title;
    var tagWords = ['MaisonHenius', 'NichePerfume']
      .concat(d.focus ? [hashtag(d.focus)] : [])
      .concat(String(d.tags || '').split(',').map(hashtag))
      .concat(['ArtisanPerfume', 'Jordan', 'FragranceLovers'])
      .filter(Boolean);
    var tags = Array.from(new Set(tagWords));
    var t = function (n) { return tags.slice(0, n).map(function (x) { return '#' + x; }).join(' '); };

    var xBase = d.title + '. ' + teaser;
    var xTail = '\n\n' + link + ' ' + t(2);
    var xText = cut(xBase, 280 - xLength(xTail)) + xTail;
    while (xLength(xText) > 280 && xBase.length > 20) { xBase = xBase.slice(0, -10); xText = cut(xBase, 280 - xLength(xTail)) + xTail; }

    return {
      facebook: teaser + '\n\nRead the story on the Maison Henius Journal:\n' + link,
      linkedin: d.title + '\n\n' + teaser + '\n\nFrom the Maison Henius Journal, a niche perfume house rooted in Jordan and made in France.\n' + link + '\n\n' + t(3),
      x: xText,
      pinterest_title: cut(d.title + (d.focus ? ' | ' + d.focus.replace(/^\w/, function (c) { return c.toUpperCase(); }) : ''), 100),
      pinterest: cut(teaser + ' ' + (d.focus ? 'A story about ' + d.focus + ' from Maison Henius, a niche perfume house rooted in Jordan.' : 'From Maison Henius, a niche perfume house rooted in Jordan.'), 480),
      tiktok: cut(hook, 150) + '\n\nFull story: maisonhenius.com/journal\n\n' + t(6),
      whatsapp: d.title + '\n\n' + teaser + '\n\n' + link
    };
  }

  /* ── Drawing ──────────────────────────────────────────────────────────── */
  var imgCache = {};
  function loadImage(src) {
    if (!src) return Promise.resolve(null);
    if (imgCache[src]) return imgCache[src];
    imgCache[src] = new Promise(function (resolve) {
      var img = new Image();
      // Same-site pictures need nothing; Supabase pictures allow cross-site reading.
      if (/^https?:/i.test(src) && src.indexOf(location.origin) !== 0) img.crossOrigin = 'anonymous';
      img.onload = function () { resolve(img); };
      img.onerror = function () { delete imgCache[src]; resolve(null); };
      img.src = src;
    });
    return imgCache[src];
  }
  var fontsReady = null;
  function loadFonts() {
    if (fontsReady) return fontsReady;
    if (!document.fonts || !document.fonts.load) return (fontsReady = Promise.resolve());
    fontsReady = Promise.all([
      document.fonts.load('italic 300 80px "Cormorant Garamond"'),
      document.fonts.load('500 24px "Montserrat"')
    ]).catch(function () {});
    return fontsReady;
  }

  function spaced(ctx, text, x, y, spacing) {
    // Wide-tracked capitals, centred on x (canvas letterSpacing where available).
    if ('letterSpacing' in ctx) {
      ctx.letterSpacing = spacing + 'px';
      ctx.textAlign = 'center';
      ctx.fillText(text, x + spacing / 2, y);
      ctx.letterSpacing = '0px';
      return;
    }
    var w = 0, i;
    for (i = 0; i < text.length; i++) w += ctx.measureText(text[i]).width + spacing;
    w -= spacing;
    var cx = x - w / 2;
    ctx.textAlign = 'left';
    for (i = 0; i < text.length; i++) { ctx.fillText(text[i], cx, y); cx += ctx.measureText(text[i]).width + spacing; }
    ctx.textAlign = 'center';
  }
  function wrap(ctx, text, maxW) {
    var words = String(text || '').split(/\s+/).filter(Boolean), lines = [], line = '';
    words.forEach(function (w) {
      var test = line ? line + ' ' + w : w;
      if (ctx.measureText(test).width > maxW && line) { lines.push(line); line = w; } else { line = test; }
    });
    if (line) lines.push(line);
    return lines;
  }

  function draw(canvas, f, d, photo, logo) {
    var W = f.w, H = f.h, ctx = canvas.getContext('2d');
    canvas.width = W; canvas.height = H;
    var base = Math.min(W, H * 0.8);
    ctx.fillStyle = INK; ctx.fillRect(0, 0, W, H);

    if (photo) {
      var s = Math.max(W / photo.naturalWidth, H / photo.naturalHeight);
      var pw = photo.naturalWidth * s, ph = photo.naturalHeight * s;
      ctx.drawImage(photo, (W - pw) / 2, (H - ph) / 2.4, pw, ph);
    } else {
      var g0 = ctx.createRadialGradient(W / 2, H * 0.35, 10, W / 2, H * 0.35, H);
      g0.addColorStop(0, '#3a2a12'); g0.addColorStop(1, INK);
      ctx.fillStyle = g0; ctx.fillRect(0, 0, W, H);
    }
    // Darken the top (logo) and the lower half (text) so ivory and gold stay readable.
    var gt = ctx.createLinearGradient(0, 0, 0, H * 0.28);
    gt.addColorStop(0, 'rgba(10,10,8,0.6)'); gt.addColorStop(1, 'rgba(10,10,8,0)');
    ctx.fillStyle = gt; ctx.fillRect(0, 0, W, H * 0.28);
    var gb = ctx.createLinearGradient(0, H * 0.3, 0, H);
    gb.addColorStop(0, 'rgba(10,10,8,0)'); gb.addColorStop(0.55, 'rgba(10,10,8,0.72)'); gb.addColorStop(1, 'rgba(10,10,8,0.94)');
    ctx.fillStyle = gb; ctx.fillRect(0, H * 0.3, W, H * 0.7);

    var top = H * f.top, bottom = H - H * f.bottom, margin = W * (f.id === 'square' ? 0.12 : 0.09);
    if (logo) {
      var ls = base * 0.12;
      ctx.drawImage(logo, (W - ls) / 2, top, ls, ls);
    }

    ctx.textBaseline = 'alphabetic';
    ctx.textAlign = 'center';
    // Footer line
    var small = Math.max(16, base * 0.026);
    ctx.font = '500 ' + small + 'px Montserrat, Arial, sans-serif';
    ctx.fillStyle = GOLD;
    spaced(ctx, 'THE JOURNAL  ·  MAISONHENIUS.COM', W / 2, bottom, small * 0.32);

    // Title: largest size that fits in 4 lines
    var size = base * (f.id === 'link' ? 0.1 : 0.088), lines, lh;
    for (var k = 0; k < 14; k++) {
      ctx.font = 'italic 300 ' + size + 'px "Cormorant Garamond", Georgia, serif';
      lines = wrap(ctx, d.title || 'Untitled story', W - margin * 2);
      if (lines.length <= (f.id === 'link' ? 3 : 4)) break;
      size *= 0.92;
    }
    lh = size * 1.08;
    var titleBottom = bottom - small * 2.6;
    var titleTop = titleBottom - lh * (lines.length - 1) - size * 0.8;
    ctx.fillStyle = IVORY;
    lines.forEach(function (l, i) { ctx.fillText(l, W / 2, titleBottom - lh * (lines.length - 1 - i)); });

    // Gold rule + category above the title
    var ruleY = titleTop - size * 0.45;
    ctx.fillStyle = GOLD;
    ctx.fillRect(W / 2 - base * 0.04, ruleY, base * 0.08, Math.max(1.5, base * 0.0025));
    if (d.category) {
      ctx.font = '500 ' + small + 'px Montserrat, Arial, sans-serif';
      spaced(ctx, String(d.category).toUpperCase(), W / 2, ruleY - small * 1.3, small * 0.32);
    }
  }

  /* ── Public: init ─────────────────────────────────────────────────────── */
  window.MHJournalShare = {
    init: function (o) {
      var $ = o.$, captions = {}, edited = {}, drawn = {}, timer = null, lastKey = '';
      var grid = document.getElementById('kitGrid'), capsBox = document.getElementById('kitCaps');
      var note = document.getElementById('kitNote');

      // Picture cards
      FORMATS.forEach(function (f) {
        var card = document.createElement('div');
        card.className = 'kit-card' + (f.w > f.h ? ' kit-card--wide' : '');
        card.innerHTML =
          '<div class="kit-card__frame"><canvas data-fmt="' + f.id + '" aria-label="' + f.label + ' picture"></canvas></div>' +
          '<div class="kit-card__meta"><b>' + f.label + '</b> <span>' + f.ratio + ' · ' + f.w + '×' + f.h + '</span>' +
          '<span class="kit-card__use">' + f.use + '</span></div>' +
          '<div class="kit-card__btns"><button type="button" class="btn btn--ghost btn--small" data-dl="' + f.id + '">Download</button>' +
          (f.id === 'link' ? '<button type="button" class="btn btn--ghost btn--small" data-og="1">Use as share picture</button>' : '') +
          '</div>';
        grid.appendChild(card);
      });

      // Caption cards
      PLATFORMS.forEach(function (p) {
        var box = document.createElement('div');
        box.className = 'cap';
        box.innerHTML =
          '<div class="cap__head"><label for="cap_' + p.id + '">' + p.label + '</label><span class="count" id="capc_' + p.id + '"></span></div>' +
          '<textarea id="cap_' + p.id + '" rows="' + (p.max <= 100 ? 2 : 4) + '"></textarea>' +
          '<div class="cap__foot"><span class="hint">' + p.hint + '</span>' +
          '<span class="cap__btns"><button type="button" class="btn btn--ghost btn--small" data-copy="' + p.id + '">Copy</button>' +
          (p.id === 'x' || p.id === 'whatsapp' || p.id === 'pinterest' ? '<button type="button" class="btn btn--ghost btn--small" data-open="' + p.id + '">Open ' + (p.id === 'x' ? 'X' : p.id === 'whatsapp' ? 'WhatsApp' : 'Pinterest') + '</button>' : '') +
          '</span></div>';
        capsBox.appendChild(box);
        var ta = box.querySelector('textarea');
        ta.addEventListener('input', function () { edited[p.id] = true; captions[p.id] = ta.value; count(p); grow(ta); o.onEdit(); });
      });

      function grow(ta) { ta.style.height = 'auto'; ta.style.height = (ta.scrollHeight + 2) + 'px'; }
      function count(p) {
        var v = captions[p.id] || '', n = p.id === 'x' ? xLength(v) : v.length, c = document.getElementById('capc_' + p.id);
        c.textContent = n + ' / ' + p.max;
        c.className = 'count' + (n === 0 ? '' : n > p.max ? ' warn' : ' ok');
      }
      function fillCaptions(force) {
        var s = suggest(o.getData());
        PLATFORMS.forEach(function (p) {
          if (force || !edited[p.id] || !captions[p.id]) captions[p.id] = s[p.id];
          var t = document.getElementById('cap_' + p.id); t.value = captions[p.id] || '';
          count(p); grow(t);
        });
      }

      function key(d) { return [d.title, d.category, d.hero, d.og].join('|'); }
      function redraw(force) {
        var d = o.getData(), k = key(d);
        if (!force && k === lastKey) return Promise.resolve();
        lastKey = k;
        return loadFonts().then(function () {
          return Promise.all([loadImage(d.hero), loadImage(LOGO)]);
        }).then(function (res) {
          var photo = res[0], logo = res[1];
          note.textContent = d.hero && !photo ? 'The main picture could not be loaded, so the cards use a plain background. Re-upload the picture if this persists.' :
            (!d.hero ? 'Add a main picture (Picture section) to use it in these cards.' : '');
          FORMATS.forEach(function (f) {
            var c = grid.querySelector('canvas[data-fmt="' + f.id + '"]');
            try { draw(c, f, d, photo, logo); drawn[f.id] = true; }
            catch (e) { drawn[f.id] = false; note.textContent = 'This picture cannot be drawn here (' + e.message + ').'; }
          });
        });
      }
      function blob(fmt) {
        return redraw(false).then(function () {
          var c = grid.querySelector('canvas[data-fmt="' + fmt + '"]');
          return new Promise(function (resolve, reject) {
            try { c.toBlob(function (b) { b ? resolve(b) : reject(new Error('Could not make the picture')); }, 'image/jpeg', 0.9); }
            catch (e) { reject(new Error('The main picture blocks copying. Upload it again with "Upload picture".')); }
          });
        });
      }
      function fileName(fmt) { return 'maison-henius-' + ((o.getData().slug || 'story').slice(0, 60)) + '-' + fmt + '.jpg'; }

      grid.addEventListener('click', function (e) {
        var b = e.target.closest('button'); if (!b) return;
        if (b.dataset.dl) {
          blob(b.dataset.dl).then(function (bl) {
            var a = document.createElement('a'); a.href = URL.createObjectURL(bl); a.download = fileName(b.dataset.dl);
            document.body.appendChild(a); a.click(); a.remove(); setTimeout(function () { URL.revokeObjectURL(a.href); }, 4000);
          }).catch(function (err) { note.textContent = err.message; });
        }
        if (b.dataset.og) {
          b.disabled = true; b.textContent = 'Uploading…';
          blob('link').then(function (bl) { return o.upload(new File([bl], fileName('link'), { type: 'image/jpeg' })); })
            .then(function (url) { o.setShareImage(url); b.textContent = 'Share picture set ✓'; })
            .catch(function (err) { b.textContent = 'Use as share picture'; note.textContent = 'Not uploaded: ' + err.message; })
            .then(function () { b.disabled = false; });
        }
      });
      capsBox.addEventListener('click', function (e) {
        var b = e.target.closest('button'); if (!b) return;
        var d = o.getData(), link = SITE + '/journal/' + (d.slug || '');
        if (b.dataset.copy) o.copy(captions[b.dataset.copy] || '', 'Copied.');
        if (b.dataset.open === 'x') window.open('https://x.com/intent/post?text=' + encodeURIComponent(captions.x || ''), '_blank', 'noopener');
        if (b.dataset.open === 'whatsapp') window.open('https://wa.me/?text=' + encodeURIComponent(captions.whatsapp || ''), '_blank', 'noopener');
        if (b.dataset.open === 'pinterest') {
          var media = d.og || d.hero; if (media && media[0] === '/') media = SITE + media;
          window.open('https://www.pinterest.com/pin/create/button/?url=' + encodeURIComponent(link) +
            '&media=' + encodeURIComponent(media || '') + '&description=' + encodeURIComponent((captions.pinterest_title ? captions.pinterest_title + ' | ' : '') + (captions.pinterest || '')), '_blank', 'noopener');
        }
      });
      document.getElementById('kitSuggest').addEventListener('click', function () {
        if (Object.keys(edited).length && !confirm('Replace your edited captions with fresh suggestions?')) return;
        edited = {}; fillCaptions(true); o.onEdit();
      });
      document.getElementById('kitRedraw').addEventListener('click', function () { redraw(true); });

      return {
        refresh: function () {
          clearTimeout(timer);
          timer = setTimeout(function () { redraw(false); fillCaptions(false); }, 400);
        },
        setCaptions: function (json) {
          var v = {};
          try { v = json ? JSON.parse(json) : {}; } catch (e) { v = {}; }
          captions = {}; edited = {};
          PLATFORMS.forEach(function (p) { if (typeof v[p.id] === 'string' && v[p.id]) { captions[p.id] = v[p.id]; edited[p.id] = true; } });
          fillCaptions(false);
          redraw(true);
        },
        captionsJSON: function () {
          var out = {};
          PLATFORMS.forEach(function (p) { if (edited[p.id] && captions[p.id]) out[p.id] = captions[p.id]; });
          return Object.keys(out).length ? JSON.stringify(out) : '';
        },
        caption: function (id) { return captions[id] || ''; },
        jpeg: function (fmt) { return blob(fmt || 'instagram'); },
        fileName: fileName
      };
    }
  };

  // Exposed for tests.
  window.MHJournalShare._suggest = suggest;
  window.MHJournalShare._xLength = xLength;
})();
