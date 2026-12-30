# Stremio 3.0.0 in pictures

## iPhone

These captures come from [seven launches in iOS Simulator](https://github.com/Lycro0/Stremio/actions/runs/52632676384/job/162874708801) on a disposable account-free installation. The catalogue reflects what the public provider returned on that run.

| Choose a viewer | Home | Search |
| --- | --- | --- |
| ![New installation with Me and Add Profile](screenshots/iphone-profiles.png) | ![Featured movie, Play and the first shelf](screenshots/iphone-home.png) | ![Search by title, ID or link](screenshots/iphone-search.png) |

## Windows interface

These are native Slint renders at 1280 × 720, supplied with comparable public catalogue inputs and example profiles. The player uses a still to illustrate the controls. These renders are separate from the Windows executable launch check.

| 2.0.3 | 3.0.0 |
| --- | --- |
| ![Home before](screenshots/home-203.png) | ![Home with top navigation and manual spotlight](screenshots/home-300.png) |
| ![Profile selection before](screenshots/profiles-203.png) | ![Profile selection with a lock indicator](screenshots/profiles-300.png) |

![Desktop player controls](screenshots/player-300.png)

### First run

At the minimum desktop window size of 1000 × 600 the language list scrolls independently of the setup controls. Sign-in and guest access sit side by side.

| Setup | Sign in |
| --- | --- |
| ![Choose a language](screenshots/setup.png) | ![Sign in or use the guest option](screenshots/sign-in.png) |

## Final build d869cf1

The first pair comes from the Windows production executable on a disposable hosted runner. The second pair comes from iOS Simulator. The left iPhone capture holds artwork back while live catalogue metadata loads. No personal library or credentials were used.

| Startup | After choosing Skip setup |
| --- | --- |
| ![Fullscreen Windows setup](screenshots/windows-start.png) | ![Windows sign-in](screenshots/windows-sign-in.png) |

| Artwork pending | Artwork loaded |
| --- | --- |
| ![Title available during loading](screenshots/iphone-pending.png) | ![Featured title with poster and logo](screenshots/iphone-loaded.png) |
