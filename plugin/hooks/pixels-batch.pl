# Shared by the Read and prompt hooks. One private JSON file per session.
# A generation prevents slow Reads from crossing a prompt boundary. Lock
# only state transactions, never OCR, hashing or masking.
use strict;
use warnings;
use Fcntl qw(:flock O_NOFOLLOW O_RDONLY);
use File::Temp qw(tempfile);
use JSON::PP;
use Digest::SHA qw(sha256_hex);
use Encode qw(decode_utf8 encode_utf8 FB_CROAK);
use Time::HiRes qw(time alarm);

my ($action, $dir, $sid) = splice @ARGV, 0, 3;
die unless $sid =~ /\A[A-Za-z0-9._][A-Za-z0-9._-]*\z/ && $dir =~ m{\A/};
my $file = "$dir/batch.$sid";
# The seal (Seal.swift): the SHA-256 of the file's bytes, in an extended attribute set when this
# helper writes the file. A file without it, or changed since, is no batch. The #originals code's
# check value is in a second attribute, never in the file.
my $seal = 'dev.all-caps.cheapshot.seal';
my $check = 'dev.all-caps.cheapshot.check';
# macOS always has this one; elsewhere (the tests on Linux) the one on PATH.
my $xattr = -x '/usr/bin/xattr' ? '/usr/bin/xattr' : 'xattr';
my $json = JSON::PP->new->utf8->canonical;
umask 0077;
alarm 2;
sysopen(my $lock, $dir, O_RDONLY | O_NOFOLLOW) or die $!;
die unless -d $lock && -O $lock && ((stat $lock)[2] & 07777) == 0700;
flock($lock, LOCK_EX) or die $!;

sub attribute {
    my ($name) = @_;
    # A file with no such attribute is normal here, so xattr's complaint about it is dropped.
    open(my $err, '>&', \*STDERR) or return '';
    open(STDERR, '>', '/dev/null') or return '';
    my $ok = open(my $fh, '-|', $xattr, '-p', $name, $file);
    open(STDERR, '>&', $err);
    return '' unless $ok;
    my $value = <$fh> // '';
    close $fh or return '';
    $value =~ s/\s+\z//;
    return $value;
}

sub load_batch {
    return unless -f $file && !-l $file;
    sysopen(my $fh, $file, O_RDONLY | O_NOFOLLOW) or die $!;
    local $/;
    my $bytes = <$fh> // '';
    # A "._" file beside it means the disk keeps attributes as ordinary files: no seal there.
    return if -e "$dir/._batch.$sid" || -l "$dir/._batch.$sid";
    return unless attribute($seal) eq sha256_hex($bytes);
    # Only the bytes that matched the seal are used from here on.
    my $batch = $json->decode($bytes);
    die unless $batch->{sid} eq $sid;
    $batch->{offer}{check} = attribute($check) if $batch->{offer};
    return $batch;
}

sub save_batch {
    my ($batch) = @_;
    my ($fh, $tmp) = tempfile('write.XXXXXXXXXXXX', DIR => $dir, UNLINK => 1);
    $batch->{generation} //= substr($tmp, -12);
    my $value = $batch->{offer} && delete $batch->{offer}{check};
    my $bytes = $json->encode($batch);
    $batch->{offer}{check} = $value if $batch->{offer};
    print $fh $bytes or die $!;
    close $fh or die $!;
    # Both attributes go on before the rename, so the file is never seen without them.
    system($xattr, '-w', $seal, sha256_hex($bytes), $tmp) == 0 or die;
    if ($value) { system($xattr, '-w', $check, $value, $tmp) == 0 or die }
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
# CHE-903 #originals. The offer (step 1) and the grants (step 2) live in this
# file, so the reset any other prompt runs cancels both. Names and hashes only.
sub clean_path {
    # Lexical cleanup, and a leading /private ignored, so /private/tmp/a.png and
    # /tmp/./a.png name one grant. Never touches the disk.
    my ($p) = @_;
    my @out;
    for my $part (split m{/}, $p) {
        next if $part eq '' || $part eq '.';
        if ($part eq '..') { pop @out; next }
        push @out, $part;
    }
    shift @out if @out && $out[0] eq 'private';
    return '/' . join('/', @out);
}
if ($action eq 'approve' || $action eq 'redeem' || $action eq 'revoke') {
    if (!$batch) {
        print '{"status":"none"}' if $action eq 'approve';
        exit($action eq 'redeem' ? 1 : 0);
    }
    if ($action eq 'revoke') {
        delete @$batch{qw(offer grants)};
        save_batch($batch);
        exit;
    }
    if ($action eq 'approve') {
        my ($code) = @ARGV;
        my $offer = delete $batch->{offer};
        my $status = !$offer ? 'none'
            : time - $offer->{at} >= 300 || $offer->{at} > time ? 'expired'
            : !defined $code || $code !~ /\A[0-9]{4}\z/ || sha256_hex("$sid $code") ne ($offer->{check} // '') ? 'wrong'
            : 'ok';
        if ($status ne 'ok') {
            # One try per code: anything but a match deletes the offer.
            save_batch($batch) if $offer;
            print $json->encode({status => $status});
            exit;
        }
        my %granted = map { $_->{path} => 1 } @{$offer->{files}};
        $batch->{grants} = [map { {path => $_->{path}, hash => $_->{hash}, at => time} } @{$offer->{files}}];
        $batch->{items} = [grep { !$granted{$_->{path}} } @{$batch->{items}}];
        save_batch($batch);
        print $json->encode({status => 'ok', paths => [map { $_->{path} } @{$offer->{files}}]});
        exit;
    }
    # redeem: one grant, under 300 s old, for this path.
    my $want = clean_path(decode_utf8($ARGV[0] // '', FB_CROAK));
    my $grants = $batch->{grants} || [];
    my ($hit) = grep { time - $_->{at} < 300 && $_->{at} <= time && clean_path($_->{path}) eq $want } @$grants;
    exit 1 unless $hit;
    $batch->{grants} = [grep { $_ != $hit } @$grants];
    save_batch($batch);
    print $hit->{hash};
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

    # Describe the saved queue under the lock. Only the person sees this text.
    if (@$items == 1) {
        print "the image";
    } else {
        my @names;
        for my $item (@$items[0, 1]) {
            my $name = $item->{path};
            $name =~ s{.*/}{}s;
            $name =~ s/[\p{C}\p{Zl}\p{Zp}]/?/g;
            $name = substr($name, 0, 39) . "\x{2026}" if length($name) > 40;
            push @names, $name;
        }
        print encode_utf8(join(", ", @names));
        print " +" . (@$items - 2) if @$items > 2;
    }
    exit;
}

if ($action eq 'offer') {
    # stdin {generation, files:[{path,hash}]}. Only files whose hash is still
    # the one their queue item holds are offered; the rest are printed as
    # changed. Replaces any earlier offer. Prints {code, offered, changed}.
    local $/;
    my $req = $json->decode(<STDIN>);
    die unless ($req->{generation} // '') eq ($batch->{generation} // '');
    my %queued = map { $_->{path} => $_->{hash} } @$items;
    my (@files, @changed);
    for my $f (@{$req->{files}}) {
        if (defined $queued{$f->{path}} && $queued{$f->{path}} eq $f->{hash}) { push @files, {path => $f->{path}, hash => $f->{hash}} }
        else { push @changed, $f->{path} }
    }
    delete $batch->{offer};
    my $code = '';
    if (@files) {
        # Four digits from /dev/urandom, rejection-sampled so each is equally likely.
        open(my $r, '<:raw', '/dev/urandom') or die $!;
        my $n;
        do { read($r, my $b, 2) == 2 or die; $n = unpack('n', $b) } while $n >= 60000;
        close $r;
        $code = sprintf('%04d', $n % 10000);
        # Only a check value is kept, and not in the file: save_batch puts it in
        # an attribute, which file tools do not show. A shell is not covered;
        # limits in the docs (claude-code.md, "Originals").
        $batch->{offer} = {check => sha256_hex("$sid $code"), at => time, files => \@files};
    }
    save_batch($batch);
    print $json->encode({code => $code, offered => [map { $_->{path} } @files], changed => \@changed});
    exit;
}

# Only a fully formatted reply may consume references. A new prompt
# supersedes this reply. A new Read of the same path keeps its own place.
if ($action eq 'commit') {
    local $/;
    my $receipt = $json->decode(<STDIN>);
    die unless $receipt->{generation} eq $batch->{generation};
    my $shown = $receipt->{shown};
    if (keys %$shown) {
        @$items = grep {
            ($shown->{$_->{path}} // 0) != $_->{at}
                && (!$receipt->{raw} || $_->{at} > $receipt->{started})
        } @$items;
        save_batch($batch);
    }
    exit;
}

die unless $action eq 'take' || $action eq 'raw';
# Freeze this page before hashing. A second prompt arriving during hashing
# supersedes this one, so two prompts cannot spend the same references.
my $started = time;
delete $batch->{generation};
save_batch($batch);
flock($lock, LOCK_UN) or die $!;
alarm 0;
my $deadline = time + 5;
my (@selected, %discard);
while (@$items && @selected < ($action eq 'raw' ? 1 : 4)) {
    last if time >= $deadline;
    my $item = shift @$items;
    my $path = $item->{path};
    unless ($path =~ m{\A/} && $path !~ /[[:cntrl:]\]]/ && -f encode_utf8($path)) {
        $discard{$path} = $item->{at};
        next;
    }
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
    # Interrupted or unreadable hashes are retryable. Only a completed
    # mismatch proves the referenced bytes have changed.
    next unless close($pipe) && defined $line && $line =~ /\A([0-9a-f]{64}) /;
    if ($1 eq $item->{hash}) { push @selected, $item }
    else { $discard{$path} = $item->{at} }
}
alarm 2;
flock($lock, LOCK_EX) or die $!;
my $current = load_batch();
die unless $current && $current->{generation} eq $batch->{generation};
# Preserve new Reads that completed while the page was being checked.
my %live = map { $_->{path} => $_->{at} } @{$current->{items}};
@selected = grep { time - $_->{at} < 300 && ($live{$_->{path}} // 0) == $_->{at} } @selected;
my @valid = grep {
    time - $_->{at} < 300 && ($discard{$_->{path}} // 0) != $_->{at}
} @{$current->{items}};
$current->{items} = \@valid;
save_batch($current);
print $json->encode({
    generation => $current->{generation}, started => $started,
    paths => [map { $_->{path} } @selected], times => [map { $_->{at} } @selected],
    hashes => [map { $_->{hash} } @selected],
    remaining => $action eq 'raw' ? 0 : scalar(@valid) - scalar(@selected),
    raw => $action eq 'raw' ? 1 : 0,
});
