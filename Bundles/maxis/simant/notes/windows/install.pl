#!/usr/bin/perl
# Installs SimAnt for Windows into <dest> from what the person gave, <given>:
# either its install disk, whose files are compressed (SZDD, Microsoft's
# COMPRESS.EXE) with the first letter of each name replaced by "_" and named
# in full in APPSETUP.INF, or a folder it was already installed in (holding
# SIMANTW.EXE), which is copied as it is. Does what its setup (ANTSETUP.EXE)
# does but for the Program Manager group.
use strict;
use warnings;
use File::Find;
use File::Path qw(make_path);
use File::Copy qw(copy);

my ($given, $dest) = @ARGV;
die "usage: install.pl <given> <dest>\n" unless defined $dest;

# Every file under <given>, by its path in lower case, to find a name
# whatever case the disc or folder has it in.
my %files;
find({ no_chdir => 1, wanted => sub {
    return unless -f $_;
    (my $rel = substr($_, length($given) + 1)) =~ tr/A-Z/a-z/;
    $files{$rel} = $_;
} }, $given);

make_path($dest);

my ($installed) = grep { m{(^|/)simantw\.exe$} } sort keys %files;
if (defined $installed) {
    (my $folder = $installed) =~ s{/?simantw\.exe$}{};
    for my $rel (sort keys %files) {
        next unless $folder eq '' || index($rel, "$folder/") == 0;
        my $sub = $folder eq '' ? $rel : substr($rel, length($folder) + 1);
        my $to = "$dest/" . uc($sub);
        (my $dir = $to) =~ s{/[^/]*$}{};
        make_path($dir);
        copy($files{$rel}, $to) or die "copying $rel: $!\n";
    }
    print "Copied the installed copy in $folder\n";
    exit 0;
}

my ($inf) = grep { m{(^|/)appsetup\.inf$} } sort keys %files;
die "Neither SIMANTW.EXE nor APPSETUP.INF is in what was given\n" unless defined $inf;
(my $disk = $inf) =~ s{/?appsetup\.inf$}{};
$disk .= '/' if $disk ne '';

open(my $fh, '<', $files{$inf}) or die "reading APPSETUP.INF: $!\n";
my $count = 0;
while (my $line = <$fh>) {
    # 1:sound\antthme1.mid,   "SimAnt AntThme1"
    next unless $line =~ /^\s*1:([^,\s]+)\s*,/;
    (my $name = lc $1) =~ tr{\\}{/};
    my ($dir, $base) = $name =~ m{^(.*/)?([^/]+)$};
    $dir //= '';
    my $packed = $disk . $dir . '_' . substr($base, 1);
    my $plain = $disk . $name;
    my $to = "$dest/" . uc($name);
    (my $todir = $to) =~ s{/[^/]*$}{};
    make_path($todir);
    if (exists $files{$packed}) {
        expand($files{$packed}, $to);
    } elsif (exists $files{$plain}) {
        copy($files{$plain}, $to) or die "copying $plain: $!\n";
    } else {
        die "$name is not on the install disk\n";
    }
    $count++;
}
close $fh;
die "APPSETUP.INF names no files\n" unless $count;
print "Installed $count files from the install disk\n";

# Its setup also stamps the exe where APPSETUP.INF's [exe] says
# (`simantw.exe, 74046`): four bytes there, and the time it was installed
# 46 bytes on. Unstamped, the game says "Program not installed correctly.
# Please re-install." and quits. The bytes are those one install wrote (its
# time 2014-08-14, and the four bytes that go with it): how the game checks
# them isn't known, but it starts with these.
open($fh, '<', $files{$inf}) or die "reading APPSETUP.INF: $!\n";
my ($stamp_at) = map { /^\s*simantw\.exe\s*,\s*(\d+)/i ? $1 : () } <$fh>;
close $fh;
die "APPSETUP.INF doesn't say where to stamp SIMANTW.EXE\n" unless defined $stamp_at;
open(my $exe, '+<:raw', "$dest/SIMANTW.EXE") or die "stamping SIMANTW.EXE: $!\n";
seek($exe, $stamp_at, 0);
read($exe, my $was, 4);
die "SIMANTW.EXE has no unstamped mark at $stamp_at\n" unless $was eq 'YYYY';
seek($exe, $stamp_at, 0);
print $exe pack('H8', '5685f600');
seek($exe, $stamp_at + 46, 0);
print $exe pack('H8', '3921ed53');
close $exe;

# SZDD: a 14-byte header ("SZDD", 0x88F02733, 'A', the replaced character,
# the expanded size), then LZSS over a 4096-byte window that starts filled
# with spaces and is written from 4096 - 16.
sub expand {
    my ($from, $to) = @_;
    open(my $in, '<:raw', $from) or die "reading $from: $!\n";
    local $/;
    my $data = <$in>;
    close $in;
    die "$from is not SZDD-compressed\n"
        unless substr($data, 0, 8) eq "SZDD\x88\xf0\x27\x33" && substr($data, 8, 1) eq 'A';
    my $size = unpack('V', substr($data, 10, 4));
    my @window = (0x20) x 4096;
    my $pos = 4096 - 16;
    my $out = '';
    my $i = 14;
    my $n = length $data;
    while ($i < $n) {
        my $control = ord substr($data, $i++, 1);
        for my $bit (0 .. 7) {
            last if $i >= $n;
            if ($control & (1 << $bit)) {
                my $c = ord substr($data, $i++, 1);
                $out .= chr $c;
                $window[$pos] = $c;
                $pos = ($pos + 1) & 0xfff;
            } else {
                last if $i + 1 >= $n;
                my $b1 = ord substr($data, $i++, 1);
                my $b2 = ord substr($data, $i++, 1);
                my $offset = $b1 | (($b2 & 0xf0) << 4);
                my $length = ($b2 & 0x0f) + 3;
                for my $k (0 .. $length - 1) {
                    my $c = $window[($offset + $k) & 0xfff];
                    $out .= chr $c;
                    $window[$pos] = $c;
                    $pos = ($pos + 1) & 0xfff;
                }
            }
        }
    }
    die "$from expanded to " . length($out) . " bytes, not $size\n" unless length($out) == $size;
    open(my $o, '>:raw', $to) or die "writing $to: $!\n";
    print $o $out;
    close $o;
}
