# yaml.cafe against "SEO for GTM in 2026" (December 4, 2026)

An audit of Ambient's site and listings against a 107-source playbook on how search supports go-to-market for developer tools. The playbook's short answer: search is now the eligibility layer for AI answers, clicks on informational queries are shrinking, and third-party mentions (YouTube above all) correlate with AI visibility far more than backlinks. The audit was reviewed by two Antigravity agents (Gemini 4 Neon, high), and their findings were checked against the files before any change.

## Where Ambient stands

- Downloads: 179 all time; 38 from Nov 12 to 26 (about 23 after collapsing same-day bursts), 2 from the site's button, none from search.
- Search Console, three months: 1.8% CTR, average position 40.4. Top query "claude code notifications" has 47 impressions and no clicks. Small Chinese ("codex 通知", 7) and Russian ("claude code уведомления", 2) queries exist.
- GitHub: 0 stars, 28 views from 16 visitors in two weeks.

## Checklist

| Check | Result |
|---|---|
| Content in raw HTML | Pass: the homepage serves about 4,000 words without JavaScript |
| Real 404s | Pass |
| Sitemap submitted | Google yes; Bing not confirmed |
| AI search crawlers allowed | Pass (`User-agent: *`, `Allow: /`); the comment now names Claude-SearchBot too |
| Snippet-eligible | Pass: no noindex or nosnippet |
| Core Web Vitals | Field data is collected by `perf.js`; not reviewed in this audit |
| People-first pages | Hand-written guides with sources |
| No scaled or doorway pages | Pass |
| Entity facts consistent | **Was failing**: the agent list differed across the schema, FAQ, llms.txt and guides, and OpenCode was still called beta three weeks after it left beta. Fixed |
| Software schema valid | Valid; not eligible for the Software App rich result without real ratings, which is correct for now |
| Maker / About page (P0.5) | **Was failing**: no maker page or Person anywhere. Fixed with `/about/` |
| Comparison pages fair and dated | **Was partial**: Coucou, the category's most-starred app, was missing from both; dates disagreed between the meta tag, JSON-LD and the page; one app (Heard) was named with no source. Fixed |
| Reviews requested correctly | Not applicable (not on the App Store) |
| Launch posts follow rules | Wave-2 drafts exist (docs/launch/wave-2-2026-11.md); not posted |
| Measurement live | Partial: Search Console yes; Bing Webmaster Tools AI Performance, the Search Console generative AI report and an AI-referrer view in Umami not set up |

## Changed in this PR

1. `/about/`: who makes Ambient, why, how it's built, releases. ProfilePage and Person schema; the SoftwareApplication now names its author; About is in every footer and in the sitemap.
2. Supported agents are the same everywhere: Claude Code, Codex, Gemini CLI, Antigravity, Cursor, OpenCode, and Copilot CLI in beta. The homepage schema also lists answering permission prompts from the island.
3. Both comparison pages: Coucou added from its own repo (checked December 4), Ambient's row updated, the unsourced Heard claim removed, counts corrected, all three date fields agree.
4. The top-query guide's opening answer now matches the Stop hook shown under it.
5. Every guide's `article:modified_time` now matches its JSON-LD `dateModified`.

## What matters more than on-page work (not in this PR)

The strategy reviewer's main point, which the playbook supports: with 0 stars and position 40, the bottleneck is off-site mentions, not markup.

1. **Earned mentions first** [51][52][88]: a real 30–60 second screen recording on YouTube (the README GIF is an illustration), then the wave-2 launch posts.
2. **Bing Webmaster Tools** (import from Search Console, turn on AI Performance) and `scripts/indexnow.sh` after each deploy [23][26]: about 30 minutes.
3. **Citable numbers on the site** [54][87]: the README's `scripts/measure-perf.sh` table (0.1% CPU idle, about 22 MB) could appear on the homepage and the comparison pages.
4. **A one-time prompt check** rather than a monthly panel: run 5 buyer prompts ("best free Claude Code notification app for Mac", "how do I get notified when Codex needs approval") in ChatGPT, Claude, Gemini and Perplexity, and note which pages they cite. Those pages are the outreach list [53][106]. A tracked panel needs 10+ runs per prompt [70] and is worth it only after mentions exist.
5. **Guide bylines**: if guides switch their author to the Person, add a visible "By Vivek Yadav" byline so the schema matches the page.

Judgment calls left open: merging overlapping guides (the reviewer suggested it; they target different intents, so not done), a Chinese-language page (demand is too small yet), and README cleanup (`/Volumes/Models` notes, the illustration GIF).
