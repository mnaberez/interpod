# Requirements:
#  - as6500 and aslink from ASxxxx (http://shop-pdp.net/ashtml/asxxxx.htm)
#  - srec_cat from SRecord (https://srecord.sourceforge.net/)

# default build target
all: interpod-1.6.bin diff

# assemble the source to a 2K binary
# (built as "out" because asxxxx truncates "interpod-1.6" at the dot)
interpod-1.6.bin: interpod-1.6.asm
	cp -f interpod-1.6.asm out.asm
	as6500 -l -o out.asm
	rm -f out.asm
	aslink -i out
	srec_cat out.hex -intel -offset -0xF800 -o interpod-1.6.bin -binary
	mv -f out.lst interpod-1.6.lst

# show the assembler listing file
list: interpod-1.6.bin
	cat interpod-1.6.lst

# compare the assembled binary against the original binary
# "sp2516.bin" dumped by Chuck Hutchins
diff: interpod-1.6.bin
	echo "7659c45b73f577233f7657c4da9141dcfe8b6d97" > original.sha1
	openssl sha1 interpod-1.6.bin | cut -d ' ' -f 2 > interpod-1.6.sha1
	diff original.sha1 interpod-1.6.sha1

# remove all build artifacts
clean:
	rm -f *.bin *.lst *.sha1 out.*
