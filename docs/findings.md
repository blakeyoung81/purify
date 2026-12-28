# How Cleaner One works, and what Purify does differently

Looked at in December 2026: Cleaner One 6.5.3 as installed from the Mac App Store, and its screens. Nothing was removed. Purify (called Tidemark at the time) is not connected to Trend Micro, and uses none of its code or artwork.

## Method

The skill is [gryszzz/reverse-engineer-everything](https://github.com/gryszzz/reverse-engineer-everything), read at commit `3e8f7df`. It was picked over `mrsandipmandal/reverse-engineer-everything` because it holds real agent skills and covers macOS. Its method was followed (set the scope, collect evidence, keep seen and guessed apart, list unknowns). Its tools were not installed or run.

## Seen directly

- It is a sandboxed Mac App Store app. It includes Firebase, Dropbox and Lottie frameworks.
- Its cleaning rules sit in data files that do not open as normal property lists and look encrypted. They were left closed.
- One readable list holds 42 code and library file types to ignore, such as js, py and dylib.
- Its text says duplicates are only checked above 64 KB, and offers instant deletion or the Trash.
- The junk list matches the folders in `~/Library/Caches` and `~/.cache`, and Application Caches and Logs start ticked, which was most of the junk total.
- Those ticks include `uv`, `huggingface` and `codex-runtimes`, which must be downloaded again, and folders made by the user's own projects.
- About two thirds of the duplicate files were preselected.
- The "recoverable" figure adds junk, big files, duplicates and similar photos together.
- Some diagnostics rows promote other Trend Micro products.

## Inferred

- That total can count one file more than once, because a big file can also be a duplicate.

## Not known

- The exact rules, since the rule files were left closed.
- Whether it allows for files that share storage on APFS.

## What changed in Purify

| Cleaner One | Purify |
| --- | --- |
| Caches ticked from the start | Nothing ticked until you ask |
| One "junk" label | Rebuilds itself, Downloads again, or Check first, with the consequence |
| One combined "recoverable" total | Each total stands alone; the headline counts only what rebuilds itself |
| Duplicate sizes added up | Counts only space that would really come back |
| Many duplicates preselected | Copies inside code projects are labelled and never ticked in bulk |
| Separate review on each page | One review list across all pages |
| Instant deletion offered | Trash first, with put back and a history |
| Product promotions in diagnostics | Four real macOS protection checks |

## Speed

On one Mac with about 6.8 million files in the home folder, a scan took 25 to 30 seconds once macOS had the folder list in memory, and 234 seconds the first time. Much of what looks like duplicate space there would not come back, or sat inside code projects, which is why Purify counts and labels it separately.

## Not tested

- The real macOS Trash and any cleanup of real files. Removal was only tried on made-up files.
- The Photos library check, which needs the user's permission.
- A first launch from Finder with macOS permission prompts.
