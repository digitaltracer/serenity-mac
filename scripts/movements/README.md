# 3D movements

`build.py` packs the exercise movements the app bundles in `Serenity/Resources/Movements.pack`.

- `links.csv` pairs a library exercise with a clip. `how` says why: the same slug, the same words in the same order, or a pair reviewed by hand.
- `views.json` has a better camera angle for mistakes the author's angle hides, and `null` for mistakes a body's shape doesn't show, such as rushing. Those are only written out.
- `skin.jpg` is the source's male skin at half size.

The source is pinned to commit `f28f0b3`. It needs numpy; see the top of `build.py` for the commands.
