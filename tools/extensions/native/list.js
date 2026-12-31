    const valid = servers.filter(s=>publicServer(s.url) && s.name && s.name.length<=60 && !/[\x00-\x1f\x7f]/.test(s.name)).slice(0,32).map(s=>({...s,url:eriPlayerLink(s.url)}));
    if (!valid.length) return {type:"browser",url:pageUrl};
    const priority = ({ name, url }) => {
      if (webOnly(url)) return PRIORITY.length + 1;
      if (directType(url)) return -1;
      const rank = PRIORITY.findIndex(re => re.test(name) || re.test(this._origin(url)));
      return rank < 0 ? PRIORITY.length : rank;
    };
    valid.sort((a, b) => priority(a) - priority(b));
    this._serverNames = Object.fromEntries(valid.map(s => [s.url, s.name]));
    const serverChoices = Object.fromEntries(valid.map(s => [audio + s.name, s.url]));
    const referers = Object.fromEntries(valid.map(s => [audio + s.name, this._refererFor(s.url)]));
    const baseHeaders = {
      "X-Servers": JSON.stringify(serverChoices),
      "X-Server-Referers": JSON.stringify(referers),
    };

    const start = Date.now();
    for (const {name, url: embedUrl} of valid) {
      if (Date.now()-start>14000) break;
      if (webOnly(embedUrl)) continue;
      let result = null;
      try {
        result = await this._extract(name, embedUrl);
      } catch (_) {
        result = null;
      }
      if (nativeResult(result)) {
        return {
          type: result.type,
          browserFallbackUrl: pageUrl,
          ...(result.downloadAllowed === false ? {downloadAllowed: false} : {}),
          serverChoices,
          url: result.url,
          headers: {
            "Referer": referers[audio + name],
            ...(result.headers || {}),
            "X-Primary-Server": audio + name,
            ...baseHeaders,
          },
        };
      }
    }

    // Nada extraÃ­ble: devolvemos la lista para que se elija a mano.
    return {
      type: "browser",
      url: pageUrl,
      serverChoices,
      headers: { ...baseHeaders, "X-Primary-Server": audio + valid[0].name },
    };
  }
