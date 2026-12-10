@echo off
rem Second Chance: start The Incredible Machine 2 from its folder, with the
rem settings beside it, at full speed (at DOSBox's default 3000 cycles it takes
rem minutes to draw its title), and quit DOSBox when it ends.
config -set cpu_cycles=max > NUL
TIM2.EXE C:\TIM2\RESOURCE.CFG
exit
