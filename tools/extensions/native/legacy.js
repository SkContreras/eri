  async _watchStreamtape(embedUrl) {
    const html = await this._get(embedUrl, "https://streamtape.com/");
    if (!html) return this._err("streamtape");
    let link =
      (html.match(/id=["']ideoolink["'][^>]*>([^<]+)</i) || [])[1] ||
      (html.match(/id=["']robotlink["'][^>]*>([^<]+)</i) || [])[1];
    if (!link) return this._err("streamtape");
    link = link.replace(/^\s+|\s+$/g, "");
    if (link.includes("' + '")) {
      const parts = link.split("' + '").map((p) => p.replace(/['"]/g, ""));
      link = parts.join("");
    }
    if (link.startsWith("//")) link = "https:" + link;
    if (!/^https?:\/\//i.test(link)) link = "https:" + link;
    return {
      type: "mp4",
      url: link,
      headers: { "Referer": embedUrl, "Origin": "https://streamtape.com/" },
    };
  }

  async _watchDood(embedUrl) {
    const html = await this._get(embedUrl, this._refererFor(embedUrl));
    if (!html) return this._err("dood");
    const pass = (html.match(/pass_md5\/([^"']+)/i) || [])[1];
    const token = (html.match(/token=([^"'&]+)/i) || [])[1];
    if (!pass) return this._fromHtml(html, embedUrl) || this._err("dood");
    const host = this._origin(embedUrl).replace(/\/$/, "");
    const tokenPath = pass.split("/").slice(0, -1).join("/");
    const body = await this._get(host + "/pass_md5/" + pass, embedUrl);
    if (!body || typeof body !== "string") return this._err("dood");
    const rnd = Math.random().toString(36).slice(2, 12);
    const url = body.trim() + rnd + (token ? "?token=" + token + "&" : "?") + "ip=0.0.0.0&token=" + (token || tokenPath);
    return {
      type: "mp4",
      url,
      headers: { "Referer": embedUrl, "Origin": host + "/" },
    };
  }

  async _watchNetu(embedUrl) {
    const vid = (embedUrl.match(/[?&]vid=([A-Za-z0-9]+)/) || [])[1];
    let html = "";
    try {
      html = await this.request("", {
        method: "POST",
        headers: {
          "Miru-Url": "https://hqq.tv/player/embed_player.php?vid=" + (vid || ""),
          "Content-Type": "application/x-www-form-urlencoded",
          "User-Agent": UA,
          "Referer": embedUrl,
          "Origin": "https://hqq.tv",
        },
        body: "vid=" + (vid || "") + "&ads=1&b=1",
      });
    } catch (_) {}
    if (!html) html = await this._get(embedUrl, "https://hqq.tv/");
    const m =
      (html && html.match(/file\s*:\s*["']([^"']+\.m3u8[^"']*)/i)) ||
      (html && html.match(/file\s*:\s*["']([^"']+)["']/i));
    if (!m || !m[1]) return this._err("netu");
    const url = m[1].replace(/\\\//g, "/");
    return {
      type: /\.m3u8/i.test(url) ? "hls" : "mp4",
      url,
      headers: { "Referer": embedUrl, "Origin": "https://hqq.tv" },
    };
  }
