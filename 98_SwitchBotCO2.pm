# 98_SwitchBotCO2.pm - minimal native FHEM integration for SwitchBot Meter Pro CO2.
# Uses only BlueZ bluetoothctl (no MQTT, Python or external FHEM bridge).
# Experimental: manufacturer-data availability differs between BlueZ versions.
# Define: define CO2 SwitchBotCO2 AA:BB:CC:DD:EE:FF
package main;
use strict;
use warnings;
use Blocking;
use Time::HiRes qw(gettimeofday);
our (%defs, $readingFnAttributes);

sub SwitchBotCO2_Initialize($) {
    my ($hash) = @_;
    $hash->{DefFn}    = 'SwitchBotCO2_Define';
    $hash->{UndefFn}  = 'SwitchBotCO2_Undef';
    $hash->{SetFn}    = 'SwitchBotCO2_Set';
    $hash->{AttrList} = 'interval disable:0,1 ' . $readingFnAttributes;
}

sub SwitchBotCO2_Define($$) {
    my ($hash, $def) = @_;
    my @a = split(/\s+/, $def);
    return 'Usage: define <name> SwitchBotCO2 <BLE_MAC>' if @a != 3;
    return 'Invalid BLE MAC (expected AA:BB:CC:DD:EE:FF)'
        unless $a[2] =~ /\A(?:[0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}\z/;
    $hash->{MAC} = uc($a[2]);
    $hash->{STATE} = 'waiting for BLE';
    RemoveInternalTimer($hash);
    InternalTimer(gettimeofday() + 3, 'SwitchBotCO2_Update', $hash, 0);
    return undef;
}

sub SwitchBotCO2_Undef($$) {
    my ($hash, $arg) = @_;
    RemoveInternalTimer($hash);
    if ($hash->{helper}{RUNNING_PID}) {
        BlockingKill($hash->{helper}{RUNNING_PID});
        delete $hash->{helper}{RUNNING_PID};
    }
    return undef;
}

sub SwitchBotCO2_Set($@) {
    my ($hash, @a) = @_;
    return 'Unknown argument, choose one of refresh:noArg'
        if @a < 2 || $a[1] ne 'refresh';
    SwitchBotCO2_Update($hash);
    return undef;
}

sub SwitchBotCO2_Update($) {
    my ($hash) = @_;
    my $name = $hash->{NAME};
    RemoveInternalTimer($hash);
    my $interval = AttrVal($name, 'interval', 60);
    $interval = 60 unless $interval =~ /\A\d+\z/ && $interval >= 20;
    InternalTimer(gettimeofday() + $interval, 'SwitchBotCO2_Update', $hash, 0);
    return if AttrVal($name, 'disable', 0);
    return if $hash->{helper}{RUNNING_PID};
    $hash->{helper}{RUNNING_PID} = BlockingCall(
        'SwitchBotCO2_Worker', "$name|$hash->{MAC}",
        'SwitchBotCO2_Done', 22, 'SwitchBotCO2_Abort', $hash
    );
    readingsSingleUpdate($hash, 'state', 'scanning', 1)
        unless $hash->{READINGS}{co2};
}

# Runs as a forked FHEM worker; never blocks the main FHEM event loop.
sub SwitchBotCO2_Worker($) {
    my ($arg) = @_;
    my ($name, $mac) = split(/\|/, $arg, 2);
    my $scan = qx(LC_ALL=C /usr/bin/bluetoothctl --timeout 10 scan le 2>&1);
    my $info = qx(LC_ALL=C /usr/bin/bluetoothctl info $mac 2>&1);
    return "$name|ERR|No device data from bluetoothctl (check MAC, permissions and BlueZ)"
        if $info !~ /ManufacturerData Key:\s*0x0969/i;

    my @bytes;
    my $in_mfg = 0;
    my $in_value = 0;
    for my $line (split(/\r?\n/, $info)) {
        if ($line =~ /ManufacturerData Key:\s*0x([0-9A-Fa-f]+)/i) {
            $in_mfg = lc($1) eq '0969';
            $in_value = 0;
            @bytes = () if $in_mfg;
            next;
        }
        if ($in_mfg && $line =~ /ManufacturerData Value:/i) {
            $in_value = 1;
            next;
        }
        next unless $in_mfg && $in_value;
        # bluetoothctl emits hexdump lines with two-digit hex tokens.
        # Stop at the first non-hexdump line.
        if ($line =~ /^\s+([0-9a-fA-F]{2}(?:\s+[0-9a-fA-F]{2})*)\s*(?:\s{2,}.*)?$/) {
            push @bytes, map { hex($_) } split(/\s+/, $1);
        } else {
            last;
        }
    }

    return "$name|ERR|No 15-byte SwitchBot CO2 manufacturer payload"
        if @bytes < 15;
    my $co2 = ($bytes[13] << 8) + $bytes[14];
    return "$name|ERR|Implausible CO2 payload ($co2 ppm)"
        if $co2 < 400 || $co2 > 9999;
    my $temperature = ($bytes[9] & 0x7f) + ($bytes[8] & 0x0f) / 10;
    $temperature = -$temperature unless $bytes[9] & 0x80;
    my $humidity = $bytes[10] & 0x7f;
    return "$name|ERR|Implausible temperature/humidity payload"
        if $humidity > 100 || $temperature < -30 || $temperature > 85;
    my $rssi = ($info =~ /\bRSSI:\s*(-?\d+)/) ? $1 : '';
    return join('|', $name, 'OK', $co2, sprintf('%.1f', $temperature),
                $humidity, $rssi);
}

sub SwitchBotCO2_Done($) {
    my ($result) = @_;
    return unless defined $result;
    my ($name, $status, @rest) = split(/\|/, $result);
    my $hash = $defs{$name};
    return unless $hash;
    delete $hash->{helper}{RUNNING_PID};
    if ($status ne 'OK') {
        readingsSingleUpdate($hash, 'state', join('|', @rest), 1);
        return;
    }
    my ($co2, $temp, $humidity, $rssi) = @rest;
    readingsBeginUpdate($hash);
    readingsBulkUpdate($hash, 'co2', $co2);
    readingsBulkUpdate($hash, 'temperature', $temp);
    readingsBulkUpdate($hash, 'humidity', $humidity);
    readingsBulkUpdate($hash, 'rssi', $rssi) if defined $rssi && $rssi ne '';
    readingsBulkUpdate($hash, 'state', "$co2 ppm");
    readingsEndUpdate($hash, 1);
}

sub SwitchBotCO2_Abort($) {
    my ($hash) = @_;
    delete $hash->{helper}{RUNNING_PID};
    readingsSingleUpdate($hash, 'state', 'BLE scan timed out', 1);
}

1;
