# Vaidya

Ends a respring loop by itself. ElleKit goes to safe mode after a crash, but a SpringBoard that is killed for its memory leaves no signal and starts again and again.

- `vaidyad` runs as root outside SpringBoard and hooks nothing. The kernel tells it when SpringBoard ends and how.
- `VaidyaLogic.c`: a start is bad if SpringBoard lived less than two minutes and then crashed, hung or was killed for its memory. Three in a row within an hour are a loop. A respring by hand does not count, safe mode neither.
- `VaidyaPick.m`: the tweak that was installed or replaced last, of those that load into SpringBoard, within three days. Its files get the ending `.vaidya`; nothing is deleted. ElleKit and PreferenceLoader are never touched.
- Two more bad starts after that, or no recent change: ElleKit's safe mode.
- Some tweaks count their own starts in `/var/mobile/Library/Logs/<Name>.boot` and step aside after three that did not last (Chakra, Shani, Clear All, HyperTrade, Mudra, Dwarpal). In a loop that another tweak made they all would. Vaidya sets these counts back to two, so each gets one more start.

`vaidyad list` shows the order without changing anything. It cannot stop kernel panics.
