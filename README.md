# Lantern releases

Built update packages for **Lantern**, the station app for amateur radio operators. Lantern boxes
download their updates from here. The source code lives elsewhere; this repository holds only packages.

## Channels

| channel | what it is | versions |
|---|---|---|
| **Release** | the polished, tested version | 26, 27, 28 ... |
| **Beta** | new things first, to help test them | 26.1, 26.2 ... (builds on top of release 26) |

An owner picks the channel in Lantern: **Pi settings → Updates**. The box checks for a new version
every few hours when it is online and installs it itself (unless the owner turns that off), never
while the radio is transmitting.

## What's here

- **Releases**: one per version, holding `lantern-<version>.tar.gz` and its manifest (version, channel,
  commit, size, sha256). Beta versions are marked pre-release.
- **`channels.json`**: what each channel is on now. This is what a box reads.

Every package is checked against its sha256 before a box installs it. A package carries only code,
never anyone's station data, settings or keys.

This repository is written by Lantern's build; please don't edit it by hand.
