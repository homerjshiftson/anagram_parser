# Anagram Marketplace plugin table

Scrapes every plugin listed on the [Darkglass Anagram Marketplace](https://marketplace.anagram.shop)
and builds a sortable, filterable table: name, developer, category, price, rating, downloads,
licenses issued, release/update dates and a short description.

Data comes from the marketplace's public catalog API
(`https://api-v2.darkglass.com/marketplace/products/list`); no login is needed.

## Run locally

```powershell
powershell -ExecutionPolicy Bypass -File .\Get-AnagramPlugins.ps1
```

Writes `output/anagram_plugins.csv`, `.json` and `.html`.
Add `-Kind plugin,presets-pack` to include preset packs.

## Online

`.github/workflows/pages.yml` runs the script on every push to `main`, every day at 06:00 UTC,
and on demand (Actions tab → "Build and publish plugin table" → Run workflow),
then publishes the table to GitHub Pages.
