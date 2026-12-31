  _parseServers(html) {
    const out = [];
    const add = (label, url) => {
      if (url.startsWith("//")) url = "https:" + url;
      if (!label || label.length > 60 || /[\x00-\x1f\x7f]/.test(label) ||
          !publicServer(url) || out.some(row => row.url === url)) return;
      let name = label, n = 1;
      while (out.some(row => row.name === name)) name = label + " " + (++n);
      out.push({ name, url });
    };
    const arr = (html.match(/(?:var|let|const)\s+videos\s*=\s*(\[[\s\S]*?\])\s*(?:;|<\/script>)/i) || [])[1];
    if (!arr) return out;

    const cleanUrl = (value) => String(value || "")
      // TioAnime serializa las barras como \/ dentro de var videos.
      .replace(/\\\//g, "/")
      .replace(/\\u0026/gi, "&")
      .replace(/\\x26/gi, "&")
      .replace(/&amp;/gi, "&")
      .trim();

    // La variable actual es JSON válido; JSON.parse también desescapa \/.
    try {
      const rows = JSON.parse(arr);
      if (Array.isArray(rows)) {
        for (const row of rows) {
          if (!Array.isArray(row)) continue;
          const name = this._clean(row[0]);
          const url = cleanUrl(row[1]);
          add(name, url);
        }
        return out;
      }
    } catch (_) {}

    // Respaldo para variantes de la página que no sean JSON estricto.
    const rowRe = /\[\s*"([^"]+)"\s*,\s*"([^"]+)"\s*(?:,\s*"?[^",\]]*"?\s*,\s*"?[^",\]]*"?\s*)?\]/g;
    let m;
    while ((m = rowRe.exec(arr)) !== null) {
      const name = this._clean(m[1]);
      const url = cleanUrl(m[2]);
      add(name, url);
    }
    return out;
  }
