<#
.SYNOPSIS
  Scrapes the Darkglass Anagram Marketplace (https://marketplace.anagram.shop) and builds
  a table of all available plugins: CSV + a self-contained sortable/filterable HTML page.

.DESCRIPTION
  The marketplace is a React SPA backed by a public JSON API:
    GET https://api-v2.darkglass.com/marketplace/products/list
        ?kind=plugin|presets-pack&withAdvertisement=true&page=<1..N>&pageSize=<=20>
  No login is needed for the catalog. Max page size the API accepts is 20.

.PARAMETER Kind
  Product kinds to fetch. Default: plugin. Add 'presets-pack' to include preset packs.

.PARAMETER OutDir
  Where to write the outputs. Default: ./output next to this script.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File .\Get-AnagramPlugins.ps1
  powershell -ExecutionPolicy Bypass -File .\Get-AnagramPlugins.ps1 -Kind plugin,presets-pack
#>
[CmdletBinding()]
param(
    [ValidateSet('plugin', 'presets-pack')]
    [string[]]$Kind = @('plugin'),
    [string]$OutDir,
    [int]$DescriptionLength = 180
)

$ErrorActionPreference = 'Stop'
$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $OutDir) { $OutDir = Join-Path $ScriptDir 'output' }
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$Api      = 'https://api-v2.darkglass.com/marketplace/products/list'
$SiteBase = 'https://marketplace.anagram.shop'
$PageSize = 20   # API rejects anything larger ("Maximum items per page reached")

function Invoke-Api([string]$Url) {
    for ($try = 1; $try -le 3; $try++) {
        try {
            $r = Invoke-WebRequest -UseBasicParsing -Uri $Url -Headers @{ Origin = $SiteBase } -UserAgent 'Mozilla/5.0 (anagram-plugin-parser)'
            # Decode as UTF-8 explicitly: PS 5.1 otherwise guesses and mangles names like "Élan".
            return [Text.Encoding]::UTF8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json
        } catch {
            if ($try -eq 3) { throw }
            Start-Sleep -Seconds (2 * $try)
        }
    }
}

function Get-ShortText([string]$Text, [int]$Max) {
    if (-not $Text) { return '' }
    $t = ($Text -replace '\s+', ' ').Trim()
    if ($t.Length -le $Max) { return $t }
    $cut = $t.Substring(0, $Max)
    $dot = $cut.LastIndexOf('. ')
    if ($dot -gt ($Max * 0.5)) { return $cut.Substring(0, $dot + 1) }
    $sp = $cut.LastIndexOf(' ')
    if ($sp -gt 0) { $cut = $cut.Substring(0, $sp) }
    return $cut.TrimEnd(',', ';', ':', ' ') + '...'
}

function Get-DateOnly($v) {
    if (-not $v) { return '' }
    try { return ([datetime]$v).ToString('yyyy-MM-dd') } catch { return [string]$v }
}

$rows = New-Object System.Collections.Generic.List[object]

foreach ($k in $Kind) {
    $page = 1; $totalPages = 1
    do {
        $url = "$Api`?kind=$k&withAdvertisement=true&page=$page&pageSize=$PageSize"
        Write-Host ("[{0}] page {1}/{2}" -f $k, $page, $totalPages)
        $data = Invoke-Api $url
        $totalPages = [int]$data.totalPages

        foreach ($p in $data.licenses) {
            $ad = $p.advertisement
            $variant = $null
            if ($ad -and $ad.variants) { $variant = @($ad.variants)[0] }

            $desc = ''
            if ($ad -and $ad.description) { $desc = $ad.description } elseif ($p.description) { $desc = $p.description }

            $ratingCount = 0
            if ($p.ratings -and $p.ratings.count) {
                foreach ($prop in $p.ratings.count.PSObject.Properties) { $ratingCount += [int]$prop.Value }
            }
            $rating = $null
            if ($ratingCount -gt 0) { $rating = [double]$p.ratings.median }

            $price = 0.0
            [void][double]::TryParse([string]$p.price, [Globalization.NumberStyles]::Any, [Globalization.CultureInfo]::InvariantCulture, [ref]$price)

            $developer = ''
            if ($p.vendor -and $p.vendor.name) { $developer = $p.vendor.name } elseif ($p.author) { $developer = $p.author }



            $rows.Add([pscustomobject][ordered]@{
                Id               = [int]$p.id
                Name             = $p.name
                Developer        = $developer
                Category         = $p.category
                Price            = $price
                Rating           = $rating
                RatingCount      = $ratingCount
                Downloads        = [int]$p.download
                Purchases        = [int]$p.purchase
                Released         = Get-DateOnly $p.release_date
                Updated          = Get-DateOnly $p.updated_at
                Tags             = (($p.tags -split ',') | ForEach-Object { $_.Trim() } | Where-Object { $_ }) -join ', '
                ShortDescription = Get-ShortText $desc $DescriptionLength
                Description      = ($desc -replace '\s+', ' ').Trim()
                Url              = "$SiteBase/learn-more/$($p.id)"
                ImageUrl         = $p.img_url
                PluginUri        = $p.uri
            })
        }
        $page++
    } while ($page -le $totalPages)
}

# The list can shift while paging (new releases); drop duplicates by id.
$rows = @($rows | Sort-Object Id -Unique | Sort-Object Name)

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$stamp   = (Get-Date -Format 'yyyy-MM-dd HH:mm') + ' (UTC' + (Get-Date -Format 'zzz') + ')'
$csvPath  = Join-Path $OutDir 'anagram_plugins.csv'
$jsonPath = Join-Path $OutDir 'anagram_plugins.json'
$htmlPath = Join-Path $OutDir 'anagram_plugins.html'

$rows | Export-Csv -Path $csvPath -NoTypeInformation -Encoding UTF8
$json = $rows | ConvertTo-Json -Depth 4 -Compress
if ($rows.Count -eq 1) { $json = "[$json]" }
[IO.File]::WriteAllText($jsonPath, $json, (New-Object Text.UTF8Encoding $false))

# ---------- HTML report ----------
$template = @'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Anagram Plugin Catalog</title>
<style>
:root {
  --bg: #f6f6f4; --panel: #ffffff; --text: #1d1d1f; --muted: #6b6b70; --line: #e3e3e0;
  --accent: #0b6e4f; --accent-soft: #e2f1eb; --chip: #efefec; --hover: #f9f9f7; --warn: #a15c00;
}
@media (prefers-color-scheme: dark) {
  :root:not([data-theme="light"]) {
    --bg: #141416; --panel: #1c1c1f; --text: #ececee; --muted: #9a9aa2; --line: #2e2e33;
    --accent: #4cc79a; --accent-soft: #173a2e; --chip: #2a2a2f; --hover: #232327; --warn: #e3a64b;
  }
}
:root[data-theme="dark"] {
  --bg: #141416; --panel: #1c1c1f; --text: #ececee; --muted: #9a9aa2; --line: #2e2e33;
  --accent: #4cc79a; --accent-soft: #173a2e; --chip: #2a2a2f; --hover: #232327; --warn: #e3a64b;
}
* { box-sizing: border-box; }
body { margin: 0; background: var(--bg); color: var(--text);
  font: 14px/1.45 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
.wrap { max-width: 1500px; margin: 0 auto; padding: 24px 16px 48px; }
h1 { font-size: 22px; margin: 0 0 4px; }
.sub { color: var(--muted); margin: 0 0 18px; }
.sub a { color: var(--accent); }
.stats { display: flex; flex-wrap: wrap; gap: 10px; margin-bottom: 16px; }
.stat { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; padding: 10px 14px; min-width: 120px; }
.stat b { display: block; font-size: 20px; font-variant-numeric: tabular-nums; }
.stat span { color: var(--muted); font-size: 12px; }
.controls { display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 12px; align-items: center; }
.controls input, .controls select { background: var(--panel); color: var(--text); border: 1px solid var(--line);
  border-radius: 8px; padding: 8px 10px; font: inherit; }
.controls input[type=search] { flex: 1 1 260px; min-width: 0; }
.controls .count { color: var(--muted); margin-left: auto; font-variant-numeric: tabular-nums; }
.tablebox { background: var(--panel); border: 1px solid var(--line); border-radius: 10px; overflow: auto; max-height: 80vh; }
table { width: 100%; border-collapse: collapse; }
th, td { padding: 9px 10px; border-bottom: 1px solid var(--line); text-align: left; vertical-align: top; }
th { position: sticky; top: 0; z-index: 1; background: var(--panel); font-size: 12px; text-transform: uppercase; letter-spacing: .03em;
  color: var(--muted); cursor: pointer; user-select: none; white-space: nowrap; }
th:hover { color: var(--text); }
th.sorted { color: var(--accent); }
th.sorted::after { content: " \25B2"; font-size: 9px; }
th.sorted.desc::after { content: " \25BC"; }
tbody tr:hover { background: var(--hover); }
td.num { text-align: right; font-variant-numeric: tabular-nums; white-space: nowrap; }
th.num { text-align: right; }
.name { display: flex; gap: 10px; align-items: flex-start; min-width: 200px; }
.name img { width: 40px; height: 40px; object-fit: cover; border-radius: 6px; background: var(--chip); flex: none; }
.name a { color: var(--text); font-weight: 600; text-decoration: none; }
.name a:hover { color: var(--accent); text-decoration: underline; }
.desc { min-width: 280px; max-width: 460px; color: var(--muted); }
.desc details summary { cursor: pointer; list-style: none; }
.desc details summary::-webkit-details-marker { display: none; }
.desc details[open] summary { display: none; }
.more { color: var(--accent); font-size: 12px; white-space: nowrap; }
.chip { display: inline-block; background: var(--chip); border-radius: 999px; padding: 1px 8px; font-size: 12px; margin: 1px 2px 1px 0; white-space: nowrap; }
.free { background: var(--accent-soft); color: var(--accent); font-weight: 600; }
.flag { color: var(--warn); font-size: 12px; display: block; }
.stars { color: #d79b00; letter-spacing: -1px; }
.muted { color: var(--muted); }
@media (max-width: 700px) { .stat { flex: 1 1 40%; } }
</style>
</head>
<body>
<div class="wrap">
  <h1>Anagram Marketplace plugins</h1>
  <p class="sub">Scraped from <a href="https://marketplace.anagram.shop" target="_blank" rel="noopener">marketplace.anagram.shop</a> on __GENERATED__. Click a column header to sort. "Licenses" counts licenses issued, free ones included.</p>
  <div class="stats" id="stats"></div>
  <div class="controls">
    <input type="search" id="q" placeholder="Search name, developer, description, tags...">
    <select id="fCat"><option value="">All categories</option></select>
    <select id="fDev"><option value="">All developers</option></select>
    <select id="fPrice"><option value="">Any price</option><option value="free">Free</option><option value="paid">Paid</option></select>
    <span class="count" id="count"></span>
  </div>
  <div class="tablebox">
    <table>
      <thead><tr id="head"></tr></thead>
      <tbody id="body"></tbody>
    </table>
  </div>
</div>
<script>
const DATA = /*__DATA__*/[];
const COLS = [
  { key: 'Name',        label: 'Plugin' },
  { key: 'Developer',   label: 'Developer' },
  { key: 'Category',    label: 'Category' },
  { key: 'Price',       label: 'Price', num: true },
  { key: 'Rating',      label: 'Rating', num: true },
  { key: 'Downloads',   label: 'Downloads', num: true },
  { key: 'Purchases',   label: 'Licenses', num: true },
  { key: 'Released',    label: 'Released' },
  { key: 'Updated',     label: 'Updated' },
  { key: 'ShortDescription', label: 'Description', nosort: true },
];
let sortKey = 'Downloads', sortDesc = true;
const $ = id => document.getElementById(id);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const money = v => v === 0 ? '<span class="chip free">Free</span>'
  : new Intl.NumberFormat(undefined, { style: 'currency', currency: 'EUR' }).format(v);
const stars = r => r == null ? '<span class="muted">-</span>'
  : `<span class="stars">${'★'.repeat(Math.round(r))}${'☆'.repeat(5 - Math.round(r))}</span>`;
function fillSelect(id, values) {
  const sel = $(id);
  [...new Set(values.filter(Boolean))].sort((a, b) => a.localeCompare(b))
    .forEach(v => sel.insertAdjacentHTML('beforeend', `<option>${esc(v)}</option>`));
}
function stats() {
  const devs = new Set(DATA.map(d => d.Developer)).size;
  const free = DATA.filter(d => d.Price === 0).length;
  const paid = DATA.filter(d => d.Price !== 0);
  const avg = paid.length ? paid.reduce((s, d) => s + d.Price, 0) / paid.length : 0;
  const dl = DATA.reduce((s, d) => s + d.Downloads, 0);
  const items = [
    [DATA.length, 'items'], [devs, 'developers'], [free, 'free'], [paid.length, 'paid'],
    [money(avg), 'avg paid price'], [dl.toLocaleString(), 'total downloads'],
  ];
  $('stats').innerHTML = items.map(([v, l]) => `<div class="stat"><b>${v}</b><span>${l}</span></div>`).join('');
}
function header() {
  $('head').innerHTML = COLS.map(c =>
    `<th data-k="${c.key}" class="${c.num ? 'num' : ''} ${c.key === sortKey ? 'sorted' + (sortDesc ? ' desc' : '') : ''}">${c.label}</th>`).join('');
  $('head').querySelectorAll('th').forEach(th => th.onclick = () => {
    const k = th.dataset.k, col = COLS.find(c => c.key === k);
    if (col.nosort) return;
    if (sortKey === k) sortDesc = !sortDesc; else { sortKey = k; sortDesc = !!col.num; }
    render();
  });
}
function render() {
  header();
  const q = $('q').value.trim().toLowerCase();
  const cat = $('fCat').value, dev = $('fDev').value, price = $('fPrice').value;
  let rows = DATA.filter(d =>
    (!cat || d.Category === cat) && (!dev || d.Developer === dev) &&
    (!price || (price === 'free' ? d.Price === 0 : d.Price !== 0)) &&
    (!q || [d.Name, d.Developer, d.Category, d.Description, d.Tags].join(' ').toLowerCase().includes(q)));
  rows.sort((a, b) => {
    let x = a[sortKey], y = b[sortKey];
    if (x == null && y == null) return 0;
    if (x == null) return 1; if (y == null) return -1;
    const r = typeof x === 'number' ? x - y : String(x).localeCompare(String(y));
    return sortDesc ? -r : r;
  });
  $('count').textContent = `${rows.length} of ${DATA.length}`;
  $('body').innerHTML = rows.map(d => {
    const long = d.Description && d.Description.length > d.ShortDescription.length;
    const desc = long
      ? `<details><summary>${esc(d.ShortDescription)} <span class="more">more</span></summary>${esc(d.Description)}</details>`
      : esc(d.ShortDescription) || '<span class="muted">-</span>';
    return `<tr>
      <td><div class="name">${d.ImageUrl ? `<img loading="lazy" src="${esc(d.ImageUrl)}" alt="">` : ''}
        <div><a href="${esc(d.Url)}" target="_blank" rel="noopener">${esc(d.Name)}</a></div></div></td>
      <td>${esc(d.Developer)}</td>
      <td><span class="chip">${esc(d.Category || '-')}</span></td>
      <td class="num">${money(d.Price)}</td>
      <td class="num">${stars(d.Rating)}<small class="muted"> ${d.RatingCount ? '(' + d.RatingCount + ')' : ''}</small></td>
      <td class="num">${d.Downloads.toLocaleString()}</td>
      <td class="num">${d.Purchases.toLocaleString()}</td>
      <td class="muted">${esc(d.Released)}</td>
      <td class="muted">${esc(d.Updated)}</td>
      <td class="desc">${desc}</td>
    </tr>`;
  }).join('');
}
fillSelect('fCat', DATA.map(d => d.Category));
fillSelect('fDev', DATA.map(d => d.Developer));
['q', 'fCat', 'fDev', 'fPrice'].forEach(id => $(id).addEventListener('input', render));
stats();
render();
</script>
</body>
</html>
'@
# Keep "</script>" inside data from closing the script tag.
$safeJson = $json -replace '</', '<\/'
$html = $template.Replace('/*__DATA__*/[]', $safeJson).Replace('__GENERATED__', $stamp)
[IO.File]::WriteAllText($htmlPath, $html, (New-Object Text.UTF8Encoding $false))

$devs = @($rows | Select-Object -ExpandProperty Developer -Unique).Count
$free = @($rows | Where-Object { $_.Price -eq 0 }).Count
Write-Host ""
Write-Host ("{0} items from {1} developers ({2} free, {3} paid)" -f $rows.Count, $devs, $free, ($rows.Count - $free))
Write-Host "CSV : $csvPath"
Write-Host "JSON: $jsonPath"
Write-Host "HTML: $htmlPath"
