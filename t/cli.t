use v5.20;
use strict;
use warnings;
use Test::More;
use IPC::Open3 qw(open3);
use Symbol qw(gensym);
use File::Temp qw(tempfile);
use JSON::PP qw(decode_json encode_json);
use FindBin ();

my $script = "$FindBin::Bin/../audit.pl";
my $demo = "$FindBin::Bin/../examples/demo.json";
sub invoke {
    my (@arg) = @_;
    my $errh = gensym;
    my $pid = open3(my $in, my $out, $errh, $^X, $script, @arg);
    close $in;
    my $outtext = do { local $/; <$out> } // '';
    my $errtext = do { local $/; <$errh> } // '';
    close $out; close $errh;
    waitpid $pid, 0;
    return ($? >> 8, $outtext, $errtext);
}
sub run_case {
    my ($value,@options) = @_;
    my ($f,$name) = tempfile(UNLINK => 1);
    print {$f} encode_json($value);
    close $f;
    return invoke($name,@options);
}
sub product {
    my ($id,$from,$until) = @_;
    return {id=>$id,introduced=>$from,retired=>$until};
}
sub route {
    my ($id,$from,$to,$start,$end) = @_;
    return {id=>$id,from=>$from,to=>$to,start=>$start,end=>$end};
}
sub standard {
    return {
      as_of=>'2026-06-15',
      products=>[product('TARGET','2026-06-01',undef)],
      routes=>[route('old','ALT','OLD','2025-01-01','2026-06-15'),
                route('new','ALT','TARGET','2026-06-15',undef)],
      queries=>['ALT'],
    };
}
my ($s,$o,$e) = invoke($demo, '--strict');
is($s,1,'strict demo holds');
is($e,'','valid demo has no stderr');
my $d = decode_json($o);
is_deeply($d->{counts},{resolved=>2,overlapping_routes=>1,cycle=>1,
  not_yet_introduced=>1,retired_without_replacement=>1},'demo differentiates all finding types');
my %q = map { $_->{query}=>$_ } @{$d->{results}};
is_deeply($q{'KETTLE-2019'}{path},[qw(KETTLE-2019 KETTLE-2023 KETTLE-2026)],'transitive path');
is_deeply($q{'KTL'}{route_ids},[qw(legacy-now kettle-new)],'traces effective rules');
is($q{'KTL'}{sellable_id},'KETTLE-2026','terminal sellable endpoint');
is_deeply($q{'LOOP-A'}{cycle},[qw(LOOP-A LOOP-B LOOP-A)],'closed witness');
is_deeply([map {$_->{id}} @{$q{'VENDOR-KTL'}{active_routes}}],[qw(offer-a offer-b)],'overlap evidence sorted');

($s,$o,$e) = run_case(standard(),'--strict');
is($s,0,'adjacent boundaries do not overlap');
is(decode_json($o)->{results}[0]{sellable_id},'TARGET','new route starts on boundary');

my $v = standard();
$v->{as_of} = '2026-06-14';
($s,$o,$e) = run_case($v);
is($s,0,'non-strict report succeeds despite findings');
is_deeply(decode_json($o)->{results}[0]{path},[qw(ALT OLD)],'prior route is selected before boundary');
is(decode_json($o)->{results}[0]{status},'unknown_identifier','unknown destination is not dropped');

$v = standard();
push @{$v->{routes}}, route('dup','ALT','TARGET','2026-06-15',undef);
($s,$o,$e) = run_case($v,'--strict');
is(decode_json($o)->{results}[0]{status},'overlapping_routes','concurrent duplicate targets still flagged');

$v = standard();
push @{$v->{routes}}, route('unexpected','TARGET','ALT','2026-06-15',undef);
($s,$o,$e) = run_case($v,'--strict');
is(decode_json($o)->{results}[0]{status},'sellable_with_route','sellability and redirect are not silently conflated');

$v = standard();
$v->{as_of} = '2024-02-29';
($s,$o,$e) = run_case($v,'--strict');
is(decode_json($o)->{results}[0]{status},'alias_not_effective','valid leap day and alias outside all ranges');
$v->{as_of} = '1900-02-29';
($s,$o,$e) = run_case($v,'--strict');
is($s,2,'invalid century leap day rejected');
is($o,'','invalid input has no partial output');
like($e,qr/Gregorian/,'input diagnostic');

$v = standard();
$v->{queries} = ['ALT','ALT'];
($s,$o,$e) = run_case($v);
is($s,2,'duplicate queries rejected');
like($e,qr/duplicate query ALT/,'duplicate query named');
$v = standard();
push @{$v->{products}}, product('A','2026-06-15','2026-06-15');
($s,$o,$e) = run_case($v);
is($s,2,'zero-length lifecycle rejected');
like($e,qr/nonpositive sellable interval/,'lifecycle diagnostic');

$v = standard();
$v->{queries} = ['TARGET','ALT'];
my (undef,$first) = run_case($v,'--strict');
@{$v->{queries}} = reverse @{$v->{queries}};
@{$v->{routes}} = reverse @{$v->{routes}};
my (undef,$second) = run_case($v,'--strict');
is($first,$second,'independent source-array order yields byte-identical report');

done_testing;
