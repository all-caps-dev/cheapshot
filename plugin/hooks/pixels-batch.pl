# Shared by the Read and prompt hooks. One private JSON file per session.
# A generation prevents slow Reads from crossing a prompt boundary. Lock
# only state transactions, never OCR, hashing or masking.
use strict;
use warnings;
use Fcntl qw(:flock O_NOFOLLOW O_RDONLY);
use File::Temp qw(tempfile);
use JSON::PP;
use Encode qw(decode_utf8 encode_utf8 FB_CROAK);
use Time::HiRes qw(time alarm);

my ($action, $dir, $sid) = splice @ARGV, 0, 3;
die unless $sid =~ /\A[A-Za-z0-9._][A-Za-z0-9._-]*\z/ && $dir =~ m{\A/};
my $file = "$dir/batch.$sid";
my $json = JSON::PP->new->utf8->canonical;
umask 0077;
alarm 2;
sysopen(my $lock, $dir, O_RDONLY | O_NOFOLLOW) or die $!;
die unless -d $lock && -O $lock && ((stat $lock)[2] & 07777) == 0700;
flock($lock, LOCK_EX) or die $!;

sub load_batch {
    return unless -f $file && !-l $file;
    sysopen(my $fh, $file, O_RDONLY | O_NOFOLLOW) or die $!;
    local $/;
    my $batch = $json->decode(<$fh>);
    die unless $batch->{sid} eq $sid;
    return $batch;
}

sub save_batch {
    my ($batch) = @_;
    my ($fh, $tmp) = tempfile('write.XXXXXXXXXXXX', DIR => $dir, UNLINK => 1);
    $batch->{generation} //= substr($tmp, -12);
    print $fh $json->encode($batch) or die $!;
    close $fh or die $!;
    rename $tmp, $file or die $!;
}

if ($action eq 'reset') {
    unlink $file or die $! if -e $file || -l $file;
    exit;
}
my $batch = load_batch();
if ($action eq 'begin') {
    if (!$batch) {
        # Sweep abandoned sessions when a new batch starts, under the same lock.
        opendir(my $dh, $dir) or die $!;
        while (my $name = readdir $dh) {
            next unless $name =~ /\A(?:batch|last)\.[A-Za-z0-9._-]+\z/;
            my $old = "$dir/$name";
            unlink $old if !-l $old && -f $old && time - (stat $old)[9] > 301;
        }
        closedir $dh;
        $batch = {sid => $sid, items => []};
        save_batch($batch);
    }
    print $batch->{generation};
    exit;
}
die unless $batch;
my $items = $batch->{items};
@$items = grep { $_->{at} <= time && time - $_->{at} < 300 } @$items;
if ($action eq 'save') {
    my ($generation, $path, $hash) = @ARGV;
    die unless $generation eq $batch->{generation} && $hash =~ /\A[0-9a-f]{64}\z/;
    $path = decode_utf8($path, FB_CROAK);
    # Swift deduplicates by path. Keep the newest reference for each image.
    @$items = grep { $_->{path} ne $path } @$items;
    unshift @$items, {path => $path, hash => $hash, at => time};
    save_batch($batch);
    exit;
}

die unless $action eq 'take' || $action eq 'raw';
# Freeze this page before hashing. A second prompt arriving during hashing
# supersedes this one, so two prompts cannot spend the same references.
delete $batch->{generation};
save_batch($batch);
flock($lock, LOCK_UN) or die $!;
alarm 0;
my $deadline = time + 5;
my (@selected, %checked);
while (@$items && @selected < ($action eq 'raw' ? 1 : 4)) {
    last if time >= $deadline;
    my $item = shift @$items;
    my $path = $item->{path};
    $checked{$path} = $item->{at};
    next unless $path =~ m{\A/} && $path !~ /[[:cntrl:]\]]/ && -f encode_utf8($path);
    # One five-second budget across the whole page. Inherit the alarm
    # across exec so a stalled hash cannot consume the masker's budget.
    my $pid = open(my $pipe, '-|');
    die $! unless defined $pid;
    if (!$pid) {
        my $left = $deadline - time;
        exit 1 unless $left > 0;
        alarm $left;
        exec 'shasum', '-a', '256', encode_utf8($path) or die $!;
    }
    my $line = <$pipe>;
    next unless close($pipe) && defined $line && $line =~ /\A([0-9a-f]{64}) / && $1 eq $item->{hash};
    push @selected, $item;
}
alarm 2;
flock($lock, LOCK_EX) or die $!;
my $current = load_batch();
die unless $current && $current->{generation} eq $batch->{generation};
# Preserve new Reads that completed while the page was being checked.
my %live = map { $_->{path} => $_->{at} } @{$current->{items}};
@selected = grep { time - $_->{at} < 300 && ($live{$_->{path}} // 0) == $_->{at} } @selected;
my @rest = grep {
    time - $_->{at} < 300 && ($checked{$_->{path}} // 0) != $_->{at}
} @{$current->{items}};
@rest = () if $action eq 'raw';
$current->{items} = \@rest;
save_batch($current);
print $json->encode({paths => [map { $_->{path} } @selected], remaining => scalar @rest});
