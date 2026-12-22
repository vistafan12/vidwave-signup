# VidWave Sign-In

Lets you use the old YouTube app from Google (the one from 2012-2013) with [VidWave](https://vidwave.me).

It sends the app to VidWave instead of Google's servers, so you can sign in, watch videos, subscribe and comment.

## What you need

- a jailbroken device with iOS 5 or newer
- the YouTube app from Google (`com.google.ios.youtube`). Tried on 1.1.0, 1.4.0, 2.0.0 and 2.2.0, other versions may or may not work
- a VidWave account and an app password (Account Settings > App Passwords)

## Install

Add this source in Cydia and install VidWave Sign-In:

    http://gdata.vidwave.me/cydia/

Then sign in with your VidWave username and the **app password**. Your normal password won't work here on purpose: these old devices can't do modern HTTPS, so everything goes over plain HTTP.

It works next to TubeRepair. If TubeRepair points to some other server, the tweak does nothing.

## Build it yourself

You need [Theos](https://theos.dev) and the iOS 10.3 SDK.

    make package FINALPACKAGE=1

The .deb will be in `packages/`. GitHub builds it on every push too.

---

The comments in the code are in Polish, sorry not sorry :D Not affiliated with Google or YouTube.

MIT License
