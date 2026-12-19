# spotprice

An interactive data visualisation of NZ electricity spot prices

This provides some cool interactive tools to understand NZ electricity prices - particularly useful for Flick
customers. For now, it's the average price by time of day, by date and by day of the week over the last year. Users can select their preferred grid exit point for exact local pricing.

[Check it out](https://spotprices.dewar.co.nz) live.

![Image of charts](https://cloud.githubusercontent.com/assets/5344417/13066623/eaa7676e-d4cc-11e5-8936-5e16addb9530.png)

## How it works

It's a static site. `scripts/build.rb` downloads the last 13 months of final energy prices and generation data from
the [EMI](https://www.emi.ea.govt.nz/) website and writes everything the pages need into `dist/`:

- `site/` copied as-is (HTML, JS, CSS and vendored libraries)
- `data/prices/<NODE>.csv` - 12 months of half-hourly prices for each grid exit point
- `data/generation.csv` - 12 months of generation by half-hour and fuel type
- `data/meta.json` - the date range and the list of grid exit points (names from `data/nodes.csv`)

Downloaded EMI files are cached in `tmp/emi/`, as published files don't change.

## Building locally

Needs Ruby (see `.ruby-version`).

```bash
bundle install
ruby scripts/build.rb   # add --offline to use only cached downloads
python3 -m http.server -d dist 8000
```

Then open http://localhost:8000.

## Deployment

`.github/workflows/deploy.yml` builds and deploys to GitHub Pages on every push to `master` and daily at 20:00 UTC to
pick up new prices. It can also be run by hand from the Actions tab.

One-off setup:

1. In the repository's **Settings → Pages**, set **Source** to **GitHub Actions**.
2. Run the workflow once, then set **Custom domain** to `spotprices.dewar.co.nz` and tick **Enforce HTTPS**.
3. Point DNS at GitHub Pages: a `CNAME` record from `spotprices` to `georgedewar.github.io`.
