# The App Store listing

Everything the store shows for PDF 100, in Apple's 50 languages. Nothing here has been sent to Apple.

| Folder | What it holds |
|---|---|
| `listing/` | Name, subtitle, search words, description and picture texts, one file per language |
| `pages/` | The 30 custom product pages: who each is for, its sign, its picture order, its link into the app |
| `art/` | Draws every picture from the real app screens |
| `samples/` | Makes the invented documents and photos you see in those screens |
| `preview/` | A page to look through it all by language |
| `check.py` | Counts every field and finds repeats, brand names and prices. Must say "0 to fix" |
| `pack.py` | Makes the upload folders and the spreadsheet |

## Make it again

```
cd store/art && npm install && node render.mjs /tmp/pictures        # all languages, or name some: de-DE ja
python3 ../check.py
python3 ../pack.py /tmp/pictures /tmp/AppStore --full-pages en-US
python3 ../preview/build.py /tmp/pictures /tmp/preview
```

The screens come from the workflow "Store screens", which photographs the app on the largest iPhone.

## How the words were chosen

- What people type comes from the App Store's own suggestions in 47 countries and the top apps there, read on 31 December 2026 and 1 January 2027. No tool gave us popularity or difficulty numbers, so every word is `unscored`.
- The brand stays "PDF 100" everywhere, Hindi included. What follows it changes per country.
- Sister languages (the four Englishes, two Portugueses, two Spanishes, two Frenches) share only the core words and differ in the rest.
- No rival names, no prices, no "best", no "free" in names, subtitles or pictures.

## Custom product pages

Apple allows 70. They can only be made once the app is live, and their search words must come from the approved search word field of that language. One word can lead to one page only, so some pages have no search words. Those work through their own link, in ads, posts and emails.

Start with the ten that have search words in English. Add the rest when those bring downloads.

## In App Store Connect, in this order

1. App information and the version page: paste `metadata/`, add `screenshots/`. Start with the four Englishes and the languages you care about most.
2. The one-time unlock: turn on "Promote" so it shows on the product page. Display name "Remove ads", description "One payment. No subscription."
3. Send the app for review. Answer the encryption, ads and age rating questions.
4. When it is live: Custom Product Pages, one per folder in `custom-pages/`. Add the link, the search words and the pictures in the listed order.
5. After three to four weeks, look at each country by itself. Few views means change the words. Many views and few downloads means change the first picture.

## Not checked

- No native speaker has read the 46 languages other than English.
- Nobody has checked whether "PDF 100" is free as a trademark. We only saw no app of that name in US search.
- The app itself speaks English only. Each description says so.
