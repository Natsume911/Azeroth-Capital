# Blizzard news fixtures

Pages of Blizzard's World of Warcraft news, for the tests of
`scripts/calendar_news.py` (`scripts/test_calendar_news.py`).

`feed.html` is cut from https://news.blizzard.com/en-us/feed/world-of-warcraft
as served on 2026-12-12: two of the featured cards and five of the list
(WoW Forever's and other versions' articles), with the page's scripts,
styles and shadow-DOM templates taken out. `article-24320506.html`,
`article-24316572.html` and `article-24317684.html` are the first blocks of
those articles, with their title and their publication data
(`application/ld+json`). The podcast's text names nobody: the names of its
hosts and guests were taken out.

The card and the article `90000001` are synthetic: an announcement of
WoW Forever in the shape of the real ones (a launch date with its time, a
date without one, a season that ended, a promotion that runs until a
date), since the live page announced no date ahead when it was cut.
