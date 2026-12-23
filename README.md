# Ebonhold Community Addons

A collection of World of Warcraft 3.3.5a addons made for the **Project Ebonhold** realms, shared with the
community as a gift. Download, use, change, fork or re-share them however you like.

**Provided as is.** Nobody maintains this repository; there is no support and no promise that an addon keeps
working after a server update. If you fix or improve something, fork it and carry it on.

> Fan-made. Not affiliated with or endorsed by Project Ebonhold or Blizzard Entertainment.
> World of Warcraft is a trademark of Blizzard Entertainment, Inc.

## Install

1. Download this repository (**Code > Download ZIP**) and unpack it.
2. Copy the folders you want from `AddOns/` into your game's `Interface\AddOns` folder.
3. Restart the game (a new addon folder is only seen after a restart), then enable them on the character screen.

Updating: delete the addon's old folder before copying the new one in, so no old files stay behind. Your settings are kept.

Each folder is one addon; take only the ones you want, plus what it needs (see "Needs").

## The addons

| Addon | Command | What it does | Needs |
|---|---|---|---|
| **EBTracker** - Ebonhold Tracker | `/ebt` | Raid bosses still to loot on each character, Call Board weeklies and Death Contracts per character, Soul Ash achievements | Optional: EBInventory |
| **EBInventory** - Ebonhold Inventory | - | Remembers what every character of your account holds (worn, bags, bank, Extended Bank, Warband Bank, and what is soulbound). Other addons can ask it: `EBInventory.Count(itemId)`, `EBInventory.CountFor(itemId, character)` | - |
| **EBCardPicker** - Card Picker | `/cards` | Picks your loot cards (boss loot, gear caches) by your own priorities - missing affix, upgrades, Marks of Torment, legendary pieces - and says why | - |
| **EBToolbox** - Toolbox | `/ebtb` | A small, movable box of buttons for the Toolbelt tools you own (Bank, Mailbox, Vendor, Anvil ...) and your filled Waystones | - |
| **EB_BagsterPlus** - Bagster Plus | `/ebbag`, `/ebbank` | Extras for DragonUI's Bagster bags: stacks shown as one icon, automatic groups in bags and bank, Bags / Packed and Groups buttons with a free slot count, a packed view of the Extended and Warband Bank, and an "Ebonhold Total" tooltip line with what your characters on this realm hold | Optional: EBInventory (for the tooltip line) |
| **EB_DragonUISettings** - DragonUI Settings | `/duo` | The full DragonUI options panel, adapted to the copy of DragonUI built into Ebonhold's client | - |
| **Auctionator** - Ebonhold edition | `/atr` | Auctionator 2.6.8 (3.3.5 Fixed) changed for Ebonhold: full scan read like Auctioneer's, prices by item id and affix, item level range in Advanced Search, Sell page in two boxes | - |
| **Auc-Util-Ebonhold** | `/aucebon` | Auctioneer module: prices per Torment version and affix in tooltips, an Ebonhold search window and searcher. Retired in favour of the Auctionator edition; kept for Auctioneer users | Auctioneer (Auc-Advanced) |

"ProjectEbonhold" in an addon's list of requirements is the server's own interface, which every Ebonhold
client has.

## Licenses and credits

- The Ebonhold addons written for this collection (EBTracker, EBInventory, EBCardPicker, EBToolbox, EB_BagsterPlus,
  Auc-Util-Ebonhold) are under the **GNU GPL v3** (`LICENSE`).
- **Auctionator** was written by **Zirco**, with the 3.3.5 "Fixed" backport by its community maintainers; this
  folder is a modified version of it and stays theirs. The original was shared without a license file; credit
  to them is kept in the addon (`## Author: Zirco`). If the original authors ask, it will be taken down.
- **EB_DragonUISettings** is based on **DragonUI_Options** by **NeticSoul and the DragonUI contributors**
  (<https://github.com/NeticSoul/DragonUI>, MIT License - `LICENSE-DragonUI.txt` in the folder). Libraries and
  fonts inside it keep their own licenses (`LICENSES/`: Ace3, NotPlater (MIT), PT Sans Narrow (OFL 1.1)).
- **Auc-Util-Ebonhold** is a module for **Auctioneer** (Norganna's AddOns, GPL); Auctioneer itself is not included.
- Libraries bundled inside any addon (LibStub, CallbackHandler, Ace3 and others) belong to their authors and
  keep their own licenses.
