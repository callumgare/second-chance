# The Russian disc

Novy Disk published the game in Russian in 2006, on one CD ("Нэнси Дрю.
Проклятье поместья Блэкмур", volume `BLACKMOOR`). It is the `cd-russian`
edition, as its installer isn't Her Interactive's:

- It is InstallShield 9.1 with a product id of its own,
  `DE5DF484-7BFC-48AF-AD7B-9EBF4184027D` (Her's disc has
  `9E38979C-FA65-476D-80C7-72F4EADE726C`), so Her disc's answer file doesn't
  fit it. `assets/disc-russian.iss` answers its six dialogs, and installs to
  `C:\Nancy Drew\The Curse of Blackmoor Manor`.
- Its `setup.ini` names the game in Windows-1251, so no title matches. Its
  product id tells the edition. The game's own data files have the same
  names on both discs, about 3,700 of 4,660, which is why the `cd` edition's
  sign, a data file in `data1.hdr`, is on this disc as well: a disc in a
  third language would be recognised by it.
- `Game.exe` is dated December 2005, newer than Her's patch, whose English
  files would replace Russian ones, so the stage doesn't apply it.
- Under an English Windows locale the installer's own text is garbled. That
  shows only if its wizard is used, which the answer file avoids.

How it was checked (2027-01-01): built from the disc, silent install in 24
seconds, 580 MB. The menu, the difficulty page and a new game's opening all
showed in Russian, with captions, speech and music, and took clicks. Saving,
loading and playing further weren't tried. `Game.ini` sends saves to the
same Documents folder as Her disc's.
