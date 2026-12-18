// ==JiruHubExtension==
// @name Mi estudio · Demo
// @package org.example.miestudio
// @version v1.0.0
// @author Estudio de ejemplo
// @lang es
// @type bangumi
// @license MIT
// @webSite https://studio.example.org
// ==/JiruHubExtension==

// La licencia indicada corresponde al script. Los vídeos de muestra son de MDN y Mux.
// Personaliza la cabecera y usa un identificador propio antes de distribuirlo.
export default class extends Extension {
  // Deja este campo vacío para probar la demo. Para publicar en tu web,
  // escribe aquí la URL HTTPS de tu catalogo.json y actualiza @webSite.
  catalogoUrl = ""

  async catalogo() {
    if (!this.catalogoUrl) return this.ejemplo()
    if (!this.catalogoUrl.startsWith("https://")) throw Error("Usa HTTPS")
    if (this.cache && Date.now() < this.caduca) return this.cache

    const respuesta = await fetch(this.catalogoUrl)
    if (!respuesta.ok) throw Error("Catálogo inaccesible, HTTP " + respuesta.status)
    const series = await respuesta.json()
    if (!Array.isArray(series)) throw Error("Se esperaba una lista de series")
    this.cache = series
    this.caduca = Date.now() + 60000
    return series
  }

  // Eri empieza en la página 1. Aquí usamos un catálogo pequeño de una página.
  async latest(page) {
    if (page > 1) return []
    const series = await this.catalogo()
    return series.map(({ title, url, cover }) => ({ title, url, cover }))
  }

  async search(query, page) {
    const texto = query.trim().toLowerCase()
    return (await this.latest(page)).filter(item =>
      item.title.toLowerCase().includes(texto)
    )
  }

  // El identificador de cada ficha debe coincidir con su url en latest y search.
  async detail(url) {
    const serie = (await this.catalogo()).find(item => item.url === url)
    if (!serie) throw Error("Serie no encontrada")
    return serie
  }

  // En esta plantilla cada episodio apunta directamente a un vídeo público.
  async watch(url) {
    if (!url.startsWith("https://")) throw Error("Usa una URL de vídeo HTTPS")
    const ruta = url.split(/[?#]/)[0].toLowerCase()
    if (ruta.endsWith(".mp4")) return { type: "mp4", url, headers: {} }
    if (ruta.endsWith(".m3u8")) return { type: "hls", url, headers: {} }
    throw Error("Se esperaba un MP4 o una lista HLS .m3u8")
  }

  async createFilter() { return {} }

  async checkUpdate(url) {
    const serie = await this.detail(url)
    const temporada = serie.episodes[serie.episodes.length - 1]
    if (!temporada || !temporada.urls.length) return ""
    return temporada.title + " · " + temporada.urls[temporada.urls.length - 1].name
  }

  // Esta ficha de demostración usa una URL de ejemplo como identificador.
  // El reproductor solo necesita conectarse a los servidores de los vídeos.
  ejemplo() {
    return [
      {
        "title": "Muestras de vídeo",
        "url": "https://studio.example.org/series/muestras/",
        "desc": "Dos temporadas de prueba, con un vídeo público en cada una.",
        "episodes": [
          {
            "title": "Temporada 1",
            "seasonNumber": 1,
            "urls": [
              {
                "name": "Episodio 1 · Flor",
                "episodeNumber": 1,
                "url": "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4"
              }
            ]
          },
          {
            "title": "Temporada 2",
            "seasonNumber": 2,
            "urls": [
              {
                "name": "Episodio 1 · Prueba HLS",
                "episodeNumber": 1,
                "url": "https://test-streams.mux.dev/x36xhzz/url_2/193039199_mp4_h264_aac_ld_7.m3u8"
              }
            ]
          }
        ]
      }
    ]
  }
}
