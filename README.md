# Unfinished Toy Bootloader for IBM PC Compatibles

I started writing a toy OS bootloader for the IBM PC BIOS, but the lack of standardization and inconsistency among PC clones made me anxious. I did not want to have to write 10 different routines to do something, and still leave open the possibility it might not work on some obscure BIOS implementation. I've since decided to target UEFI instead. I did not have the heart to delete my BIOS bootloader code, so here it is. There is no chainloading or boot entry selection, and the first sector is a Volume Boot Record (VBR) rather than a Master Boot Record (MBR). It is intended to be written to a floppy disk. It would be suitable for OS installation media but not for dual-booting.

The floppy image `loader.img` is built with `./make.sh`. There is also a script `sim.sh` to simulate `loader.img` in Bochs.
