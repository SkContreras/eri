import concurrent.futures, io, json, os, pathlib, urllib.request
from urllib.parse import urlsplit
from PIL import Image

work = pathlib.Path(os.environ['RUNNER_TEMP'])
rows = json.load(open('extensions/anime_db.json'))['animes']
rows += [dict(title=t,id=str(i+900000),cover="https://cdn.myanimelist.net/images/anime/"+c+".jpg",genres="") for i,(t,c) in enumerate([
("Frieren","1015/138006"),("Death Note","9/9453"),("Cowboy Bebop","4/19644"),("Fullmetal Alchemist: Brotherhood","1208/94745"),("Steins;Gate","1935/127974"),("Hunter x Hunter","1337/99013"),("One Punch Man","12/76049"),("Violet Evergarden","1795/95088"),("Toradora!","13/22128"),("Your Name","5/87048"),("Attack on Titan","10/47347"),("Demon Slayer","1286/99889"),("Naruto","13/17405"),("Jujutsu Kaisen","1171/109222"),("Spy x Family","1441/122795")])]
def read(url, limit, timeout=8):
    request = urllib.request.Request(url, headers={'User-Agent': 'Sameeri-UI-preview/1.0'})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        return response.read(limit)

try:
    popular = json.loads(read('https://api.jikan.moe/v4/top/anime?filter=bypopularity&limit=25', 2_000_000))
    rows += [dict(title=a['title'], id=str(a['mal_id']), cover=a['images']['jpg']['image_url'],
                  genres=', '.join(x['name'] for x in a['genres'])) for a in popular['data']]
except Exception as error:
    print('Jikan preview feed:', type(error).__name__)
def fetch(pair):
    i, row = pair
    try:
        url = row['cover']
        if urlsplit(url).scheme != 'https' or urlsplit(url).hostname not in {'s4.anilist.co','cdn.myanimelist.net','s.anilist.co'}:
            return None
        data = read(url, 4_000_000)
        image = Image.open(io.BytesIO(data)).convert('RGB')
        image.thumbnail((360,540))
        image.save(work / f'cover-{i}', format='JPEG', quality=86)
        return dict(index=i, **{key:row.get(key) for key in ['title','id','cover','genres']})
    except Exception:
        return None
with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
    downloaded = [row for row in pool.map(fetch, enumerate(rows)) if row]
(work / 'covers.json').write_text(json.dumps(list({r["title"]:r for r in downloaded}.values())[:9]))
print(f'{len(downloaded)} portadas disponibles para la vista previa.')
