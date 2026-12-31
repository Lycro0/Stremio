# Stremio 4.1.0 verification

[Release](https://github.com/Lycro0/Stremio/releases/tag/v4.1.0) · [Native builds](https://github.com/Lycro0/Stremio/actions/runs/52923431849) · [Publication](https://github.com/Lycro0/Stremio/actions/runs/52931336242) · [Release notes](NOTES-4.1.0.md)

## iPhone Home and Clips

The simulator used a fixed catalog identity for *The Glory* and fetched live metadata, artwork and video. The Home captures show the transition from artwork to muted playback. The last panel shows the same title in Clips. An earlier Clips sample showed black video before the visible scene. The simulator log did not record a reliable time to first frame.

![iPhone Home before and during playback and Clips during playback](screenshots/iphone-playback-410.jpg)

The ordinary Home, Clips, Details and Series runs used live catalog selections. Ratings and video availability depend on the title, region and provider. The rating strip scrolls horizontally.

![Home, Clips, Details and Series on iPhone](screenshots/iphone-browsing-410.jpg)

The arm64 IPA passed the device build and packaging checks. It uses build 46, version 4.1.0, iOS 16 minimum and net.lycro.stremiooled. I checked the binary for the new settings, the AVPlayerLayer reference and the absence of simulator sample flags and the old iframe loader. No physical iPhone was tested.

## Desktop

The hosted Windows build passed 193 application tests, six preview tests and 22 media integration tests. Launch and window restoration checks passed. The installer upgraded 4.0.0 in a clean Windows environment.

This local Slint layout check uses catalog images and sample viewing progress. The live trailer lookup and decoder tests ran separately.

![Desktop layout at 1280 by 720](screenshots/desktop-home-410.png)

On Linux the desktop preview worker timed out on two master playlists before the change. Selecting one compatible HLS rendition produced changing frames for *The Glory*, *Inception* and *Parasite*. In three local measurements, cold lookup and stream selection took 0.82 to 2.55 seconds. In a separate run with URLs resolved, first frames took 1.42 to 1.75 seconds. These are sample measurements. Connection, title, add-on and region affect startup time.

The portable test run passed 52 playback tests and 22 integration tests. These overlap with the hosted tests. Headless UI checks covered seeking, page navigation, scroll bounds and input focus.
