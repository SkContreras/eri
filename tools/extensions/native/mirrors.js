  _origin(url) {
    const origin = String(url).match(/^https?:\/\/[^/?#]+/i);
    return origin ? origin[0].toLowerCase() + "/" : "";
  }

  _fromHtml(html,referer) { return eriLiteral(html,referer); }
  async _watchVoe(url) {
    return new EriVoe((u,r)=>this._get(u,r),await this._base())._watchVoe(url);
  }

  async _extract(name, url) {
    if (!publicServer(url) || webOnly(url)) return null;
    const page = await this._base() + "/";
    const direct = eriMedia(url,page);
    if (direct) return direct;
    const host = eriHost(url);
    if (/(^|\.)voe\.sx$/.test(host) || /\bvoe\b/i.test(name)) return this._watchVoe(url);
    if (/(^|\.)streamtape\.com$/.test(host)) return this._watchStreamtape(url);
    if (/^(?:www\.)?(?:doodstream\.com|dooodster\.com|dood\.(?:to|watch|so))$/.test(host)) return this._watchDood(url);
    if (/(^|\.)(?:hqq\.tv|netu\.tv)$/.test(host)) return this._watchNetu(url);
    const html = await this._get(url,this._refererFor(url));
    if (typeof html !== "string") return null;
    if (/(^|\.)ok\.ru$/.test(host)) return eriOK(html,url,(u,r)=>this._get(u,r));
    const found = await eriPlayerMedia(this,html,url);
    if (found) return found;
    const nested = html.match(/<(?:iframe|embed)\b[^>]*\ssrc=["'](https:\/\/[^"']+)["']/i)?.[1];
    if (nested && publicServer(nested) && nested !== url && eriOrder(nested)<5)
      return eriResolve(this,nested,url);
    return null;
  }
