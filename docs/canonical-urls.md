# Public canonical URLs

Public group pages use `/groups/:slug`; anonymously visible huddl pages use
`/groups/:group_slug/huddlz/:id`. Their canonical links and Open Graph URLs use
Phoenix's configured endpoint URL (`PHX_SCHEME`, `PHX_HOST`, and `PHX_URL_PORT`),
never the request host. Huddl detail parameters do not affect content and are omitted from canonicals.
Group Upcoming is the base URL. The public group archive uses `?tab=past`,
with `&page=N` for pages after the first. These archive URLs have matching
self-referencing canonical and Open Graph URLs; unrelated parameters are
omitted. Invalid page values use page one, and out-of-range pages redirect to
the last page. Archive navigation is available in initial anonymous HTML.
A group's calendar (`?tab=calendar`, with `&month=YYYY-MM` and
`&day=YYYY-MM-DD`) keeps the base URL as its canonical and Open Graph URL: it
shows huddlz already listed elsewhere, and its months never end. `robots.txt`
asks crawlers to stay out of it for the same reason.

Discovery uses a self-referencing `/discover` URL retaining every query
parameter, including scope, search, location, date, sort, and pagination. This
conservative policy also retains unknown parameters rather than assuming they
are disposable. Different pages and filters are not collapsed onto unfiltered
results or page one. Existing out-of-range page handling remains in place.

Direct anonymous HTTP 200 discovery responses that succeed with zero matching
results under a narrowing filter send `X-Robots-Tag: noindex` so search engines
do not treat empty filtered searches as soft 404s. In the default `huddlz`
scope, narrowing filters are text search (`q`), event type (`event_type`),
narrowing date windows (`this_week`, `this_month`, `past`), and active location
(`lat`, `lng`, and a canonical `time_zone`). In `scope=groups`, narrowing
filters are text search (`q`) and active location. Populated searches, ordinary
unfiltered `/discover` and `/discover?scope=groups` (even when empty),
non-narrowing variants (such as `sort=newest`, `date_filter=all`, blank queries,
or unknown parameters), redirects, loading defaults, failed queries, and
authenticated views do not send `X-Robots-Tag: noindex`.

Account access responses (sign-in, registration, password reset, email
confirmation and suspension) send `X-Robots-Tag: noindex`, including variants
with `return_to` parameters or tokens. Crawlers may still follow their links.
Populated public discovery, unfiltered discovery, group, and huddl responses
remain eligible for indexing. Using a response header avoids retaining a noindex
meta tag in the root head during LiveView navigation.

Private groups, members-only huddlz, and drafts do not receive
public canonical links, even when an authorized viewer can access them.
Authorization still controls anonymous HTTP responses. Canonical links are not
an access-control mechanism. Cancelled public huddlz retain their detail page and canonical URL while their group remains public, including after their scheduled end. See [the lifecycle decision](adr/0001-public-huddl-lifecycle.md).

Each initial HTTP document contains its canonical and `og:url` in the head.
LiveView navigation retains the original root head, following native LiveView
behavior; no custom JavaScript synchronizes these tags. Direct requests to the
destination URL receive that page's metadata. This server-rendered approach
serves the launch SEO requirement while preserving live navigation. See the
[research notes](research/liveview-head-metadata.md) for the rationale.

There are no legacy HTML detail aliases or slug-history redirects in the
current router. An incorrect group slug does not resolve a huddl. Future slug
migrations and redirects belong with the actual URL migration, not speculative
routes. Sitemaps use the same verified detail paths and endpoint configuration; see
[sitemaps.md](sitemaps.md). Listing and archive pages provide on-site discovery
and do not need sitemap entries. Structured data remains separate in #162.

Runtime defaults and the checked-in Fly configuration use `https://huddlz.com`.
Requests to `www.huddlz.com` receive a permanent 301 redirect to that host,
preserving their path and query string before a LiveView page is rendered.
Keep the www DNS record and Fly certificate active so HTTPS visitors can reach
the redirect. Local verification does not establish the deployed host or
Google's selected canonical.

References:

- [Google canonical URL guidance](https://developers.google.com/search/docs/crawling-indexing/consolidate-duplicate-urls)
- [Google noindex guidance](https://developers.google.com/search/docs/crawling-indexing/block-indexing)
- [Google pagination guidance](https://developers.google.com/search/docs/specialty/ecommerce/pagination-and-incremental-page-loading)
