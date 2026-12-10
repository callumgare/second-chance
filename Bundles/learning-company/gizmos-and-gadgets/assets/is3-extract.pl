#!/usr/bin/perl
# Extracts one file from an InstallShield 3 archive (a .Z such as TLC.Z),
# whose files are compressed with PKWARE's DCL implode. The layout follows
# deark's is_z module; the decompressor is Mark Adler's blast.c, in Perl.
#   perl is3-extract.pl <archive.Z> <dir\name, any case> <output>
# The name is the file's folder in the archive and its name, joined by a
# backslash (game\32bit.ini\SSGWINCD.INI), or the name alone for a file
# at the archive's top.
use strict;
use warnings;

my ($archive, $want, $out) = @ARGV;
die "usage: is3-extract.pl <archive.Z> <name> <output>\n" unless defined $out;
open(my $fh, '<:raw', $archive) or die "$archive: $!\n";
my $z = do { local $/; <$fh> };
close $fh;
die "$archive: not an InstallShield 3 archive\n" unless unpack('V', $z) == 0x8C655D13;

my $files = unpack('v', substr($z, 12, 2));
my $list = unpack('V', substr($z, 51, 4));
my $dirs = unpack('v', substr($z, 49, 2));
my @dirname;
my $dpos = unpack('V', substr($z, 41, 4));
for (1 .. $dirs) {
    my ($n, $segment, $len) = unpack('vvv', substr($z, $dpos, 6));
    push @dirname, substr($z, $dpos + 6, $len);
    die "$archive: bad folder list\n" if $segment < 6;
    $dpos += $segment;
}
my $pos = $list;
my $found;
for (1 .. $files) {
    my $dir = unpack('v', substr($z, $pos + 1, 2));
    my ($orig, $cmpr, $at) = unpack('VVV', substr($z, $pos + 3, 12));
    my $segment = unpack('v', substr($z, $pos + 23, 2));
    my $attribs = ord(substr($z, $pos + 25, 1));
    my $namelen = ord(substr($z, $pos + 29, 1));
    my $name = substr($z, $pos + 30, $namelen);
    $name = "$dirname[$dir]\\$name" if length($dirname[$dir] // '');
    if (lc $name eq lc $want) {
        $found = [$orig, $cmpr, $at, $attribs, unpack('vv', substr($z, $pos + 15, 4))];
        last;
    }
    die "$archive: bad file list\n" if $segment < 30;
    $pos += $segment;
}
die "$archive: no $want in it\n" unless $found;
my ($orig, $cmpr, $at, $attribs, $date, $time) = @$found;
my $data = substr($z, $at, $cmpr);
my $result = ($attribs & 0x10) ? $data : blast($data);
die "$want: expected $orig bytes, got " . length($result) . "\n" unless length($result) == $orig;
open(my $oh, '>:raw', $out) or die "$out: $!\n";
print $oh $result;
close $oh;
# The file keeps its date in the archive, as a setup would leave it: a file
# dated the day of the build would look newer than the person's own copy
# of it in a store, and replace it (FilesMount.connect).
use Time::Local qw(timelocal);
my $mtime = timelocal(($time & 31) * 2, ($time >> 5) & 63, $time >> 11,
                      $date & 31, (($date >> 5) & 15) - 1, ($date >> 9) + 1980);
utime($mtime, $mtime, $out) or die "$out: $!\n";

# ---- blast: PKWARE DCL explode ----

sub construct {
    my @rep = @_;
    my @length;
    for my $b (@rep) {
        my $left = ($b >> 4) + 1;
        push @length, ($b & 15) for 1 .. $left;
    }
    my @count = (0) x 14;
    $count[$_]++ for @length;
    my @offs = (0, 0);
    $offs[$_ + 1] = $offs[$_] + $count[$_] for 1 .. 12;
    my @symbol;
    for my $s (0 .. $#length) {
        $symbol[$offs[$length[$s]]++] = $s if $length[$s];
    }
    return { count => \@count, symbol => \@symbol };
}

my ($in, $inpos, $bitbuf, $bitcnt);

sub bits {
    my ($need) = @_;
    while ($bitcnt < $need) {
        die "blast: ran out of input\n" if $inpos >= length($in);
        $bitbuf |= ord(substr($in, $inpos++, 1)) << $bitcnt;
        $bitcnt += 8;
    }
    my $val = $bitbuf & ((1 << $need) - 1);
    $bitbuf >>= $need;
    $bitcnt -= $need;
    return $val;
}

sub decode {
    my ($h) = @_;
    my ($code, $first, $index) = (0, 0, 0);
    for my $len (1 .. 13) {
        $code |= bits(1) ^ 1;    # the codes are stored inverted
        my $count = $h->{count}[$len];
        return $h->{symbol}[$index + ($code - $first)] if $code - $count < $first;
        $index += $count;
        $first += $count;
        $first <<= 1;
        $code <<= 1;
    }
    die "blast: bad code\n";
}

my ($litcode, $lencode, $distcode);

sub blast {
    ($in) = @_;
    ($inpos, $bitbuf, $bitcnt) = (0, 0, 0);
    unless ($litcode) {
        $litcode = construct(
            11, 124, 8, 7, 28, 7, 188, 13, 76, 4, 10, 8, 12, 10, 12, 10, 8, 23, 8,
            9, 7, 6, 7, 8, 7, 6, 55, 8, 23, 24, 12, 11, 7, 9, 11, 12, 6, 7, 22, 5,
            7, 24, 6, 11, 9, 6, 7, 22, 7, 11, 38, 7, 9, 8, 25, 11, 8, 11, 9, 12,
            8, 12, 5, 38, 5, 38, 5, 11, 7, 5, 6, 21, 6, 10, 53, 8, 7, 24, 10, 27,
            44, 253, 253, 253, 252, 252, 252, 13, 12, 45, 12, 45, 12, 61, 12, 45,
            44, 173);
        $lencode = construct(2, 35, 36, 53, 38, 23);
        $distcode = construct(2, 20, 53, 230, 247, 151, 248);
    }
    my @base = (3, 2, 4, 5, 6, 7, 8, 9, 10, 12, 16, 24, 40, 72, 136, 264);
    my @extra = (0, 0, 0, 0, 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 7, 8);
    my $lit = bits(8);
    die "blast: bad literal flag\n" if $lit > 1;
    my $dict = bits(8);
    die "blast: bad dictionary size\n" if $dict < 4 || $dict > 6;
    my $out = '';
    while (1) {
        if (bits(1)) {
            my $symbol = decode($lencode);
            my $len = $base[$symbol] + bits($extra[$symbol]);
            last if $len == 519;
            my $shift = $len == 2 ? 2 : $dict;
            my $dist = (decode($distcode) << $shift) + bits($shift) + 1;
            die "blast: distance too far\n" if $dist > length($out);
            # an overlapping copy repeats what it has just written
            my $start = length($out) - $dist;
            while ($len > 0) {
                my $n = $len < $dist ? $len : $dist;
                $out .= substr($out, $start, $n);
                $start += $n;
                $len -= $n;
            }
        }
        else {
            $out .= chr($lit ? decode($litcode) : bits(8));
        }
    }
    return $out;
}
