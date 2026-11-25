# Atlas compatibility patch

Source: https://github.com/jamiewest/core_ai, commit
`24a0a12af1001fc780758578b30cbfaf55eccca6`, package `foundation_models`.
Upstream license is retained in LICENSE. Only runtime sources are vendored.

The pinned Swift bridge references `OCRTool` and `BarcodeReaderTool` that are
not defined in the package or available in the Xcode 27 SDK. Conversions.swift
now throws the existing unsupported error for nonempty built-in Vision tools.
Atlas does not request these built-ins; its Dart GIS tools remain unchanged.
The standalone pubspec omits `resolution: workspace`.

Remove this path dependency and restore the upstream Git pin when a tested
upstream version fixes the missing types. Do not edit the global Pub cache.
