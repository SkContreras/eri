# IMDb ratings in Sameeri

IMDb is optional and takes precedence over AniList only for the rating component of recommendation scoring. Discovery, anime metadata, themes, relationships and trailers still use AniList/Jikan. No IMDb page scraping, automatic data harvesting, credentials, or paid subscription is included.

IMDb data must be obtained under applicable permission. For individual personal non-commercial use consult https://help.imdb.com/article/imdb/general-information/can-i-use-imdb-data-in-my-software/G5JTRESSHJBBHTGX and https://developer.imdb.com/non-commercial-datasets/. Do not distribute rating files or bundle IMDb datasets with the application. For licensed API integration consult https://data.imdb.com/documentation/api-documentation/.

In **Settings → Advanced → Catalog data → IMDb ratings**, import a UTF-8 JSON array (max 5000 entries / 2 MiB) with a manually verified one-to-one ID mapping. The following is a fictional schema example, not actual IMDb information:

```json
[{"anilistId":1,"imdbId":"tt1234567","rating":8.5}]
```

Verify that the AniList and IMDb IDs refer to the same work, season and release. Unmapped titles retain their AniList rating; the app never guesses the mapping. Imported ratings are stored locally, not transmitted to any source. Remove them with the corresponding settings action. Importing a file does not enable online discovery automatically. No dataset is supplied with this repository.

Information courtesy of IMDb (https://www.imdb.com). Used with permission (when data is obtained under applicable permission).

## Outstanding
Live IMDb catalog and metadata requires licensed access and a secure integration; no API is currently connected. Neither Flutter builds nor network/desktop behavior have been verified in this change.
