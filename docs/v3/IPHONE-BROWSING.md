# iPhone browsing preview

Build 43 uses the 3.3.0 bundle identifier and data format. It is an unsigned development build. The public Windows and iPhone release remains build 41 on iPhone.

## Finding things

- Tap during the STREMIO animation to skip it. Reduce Motion and Low Power Mode skip the animation automatically. The profile picker loads the [official How to Train Your Dragon artwork and logo from DreamWorks Animation](https://www.dreamworks.com/movies/how-to-train-your-dragon). These fixed requests contain no profile or library data. Without the images it displays STREMIO on black. No film artwork is packaged in the app. Other posters and trailers come from the configured catalog and metadata providers.
- Tap **Home** beside the red S to switch profiles. Swipe the featured card to change titles. Tap the artwork to open details. **Series** and **Films** each have a category menu and a back arrow. **Edit Home** still controls shelf order and visibility.
- **New & Hot** uses the first titles from new, popular and trending catalogs, then other visible rows. The order comes from installed catalogs. Pick a thumbnail to change the preview. A play button appears when a compatible trailer is available.
- In **Search**, the compass opens Discover. The download arrow and bell open offline files and release updates. Tap a suggestion for details or its play button for playback options.
- **Clips** puts sound, list, share and title controls on the right. The scrubber appears for direct clips with a known duration. Embedded players handle their own timeline. Widescreen footage retains its original aspect ratio.
- In **My Stremio**, tap the profile for settings or switching. **My List → See All** opens the full library with filters, sorting, favourites, watch history and batch actions. The Likes shelf remembers the latest 60 likes made on this iPhone after installing the preview. Removing a like removes the title from that shelf.
- In title details, tap the preview to play a trailer muted. The preview stays visible while scrolling in portrait. With accessibility text sizes or in landscape it scrolls with the page to leave room for content. **Sources** remains available alongside **My List**, **Rate** and **Share**. **Download** opens a file choice for HTTPS sources. Actual offline support depends on the selected provider and file.
- The **Collection** tab shows personal collections and playlists containing this title. Add or remove a title, create a collection or open the other items in it. **More Like This** uses catalog matches by genre.

## Setting up ratings

Open **My Stremio → Settings and add-ons → Browsing → Title ratings**. Existing add-on ratings have priority. Optional updates do not block title artwork, episodes, playback or downloads. Missing values stay absent.

| Source | Setup | Coverage |
| --- | --- | --- |
| Installed metadata add-ons | Existing configuration | Named scores supplied in the title metadata, including IMDb |
| [TVmaze](https://www.tvmaze.com/api) | Enabled for series by default, switch off in Title ratings | Series rating and original web channel or network, when available. Tap the source to open the show on TVmaze. Data from TVmaze under [CC BY-SA](https://creativecommons.org/licenses/by-sa/4.0/). |
| [MDBList](https://mdblist.com/preferences/) | Save your own API key | [Media Info](https://github.com/linaspurinis/api.mdblist.com/blob/main/apiary.apib) can include Rotten Tomatoes, Popcornmeter, TMDB, Trakt, Letterboxd, MyAnimeList, Metacritic and Roger Ebert. Percentages use the provider’s normalized score. |
| [OMDb](https://www.omdbapi.com/) | [Request a key](https://www.omdbapi.com/apikey.aspx) and save it | IMDb, Rotten Tomatoes and Metacritic when available. OMDb identifies its content as [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/). |

External lookups require a supported IMDb title ID. Each enabled service receives the opened title’s ID, and keyed services receive their own key. Add-on URLs, account tokens, profile names and search terms are excluded. Keys are kept in the iOS Keychain per viewer. Remove a saved key to disable that service. Removing a viewer clears the associated keys. Successful results are held in memory for up to 30 minutes, separated by profile. There is no disk response cache. Failed or mismatched responses leave the existing scores in place.

## Further API research

- [TMDB’s image language filters](https://developer.themoviedb.org/docs/image-languages) could improve featured art. A language-neutral poster can leave more space for a localized logo. The current catalog may return a poster with typography already printed on it. A fallback is still needed for titles with no neutral art.
- [TMDB regional watch providers](https://developer.themoviedb.org/reference/tv-series-watch-providers) could add a separate “Where to watch” list. The results distinguish rent, purchase and streaming by country and require JustWatch attribution. They do not supply playable Stremio sources.
- [Letterboxd](https://letterboxd.com/api-beta/access/) provides direct API access by request. [Rotten Tomatoes](https://www.rottentomatoes.com/help_desk/licensing) directs integration requests to its licensing process. This preview reads named ratings provided by configured metadata services. It does not scrape those websites or bundle third-party API keys.

## Verification

The validation workflow only builds and uploads artifacts. It cannot publish a release. The iPhone job runs the Swift suites in ios/build.sh, including rating identity, source precedence, missing values and scale tests. The simulator job captures the intro, both profile screens, Home, the series filter, a title, pending and offline artwork, Search, Clips, My Stremio and accessibility text. The simulator launch arguments are compiled out of device builds.

Manual checks on a signed device should cover profile PIN challenges, saving and removing personal API keys, the offline download lifecycle, preview sound and interruptions, and playback from an installed streaming add-on.
