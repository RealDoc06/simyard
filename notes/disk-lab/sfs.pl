# sfs.pl PATH...: Darwin statfs64 flags and type name of each path. Run inside a phone's Darling container:
#   din.sh x "perl /Volumes/SystemRoot/<host path>/sfs.pl /Volumes/SystemRoot/<device>/data/Library"
for my $p (@ARGV) {
  my $buf = "\0" x 2200;
  my $r = syscall(345, $p, $buf);
  my ($flags, $sub, $name) = unpack("x64 L L Z16", $buf);
  printf "%d flags=%#x local=%d type=%s  %s\n", $r, $flags, ($flags & 0x1000) ? 1 : 0, $name, substr($p, -40);
}
