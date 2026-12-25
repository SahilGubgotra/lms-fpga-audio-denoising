function hw_analyze(csvfile, W)
% HW_ANALYZE  Analyze REAL hardware output recorded on the Arty FPGA.
%
%   hw_analyze('hw_capture.csv')       % rp_se build (W = 10, default)
%   hw_analyze('hw_capture.csv', 16)   % if the board runs conv or se (W = 16)
%
% hw_capture.csv comes from fpga_demo/capture_uart.tcl (USB-UART capture),
% or from a Vivado ILA export. One row per audio sample:
% dbg_d (noisy input) and dbg_e (LMS output).
%
% This script
%   1. reads the CSV (hex or decimal radix)
%   2. plots noisy input vs. hardware output, and the residual-noise curve
%   3. finds where in the 4-s audio loop the capture started, lines it up
%      with the clean speech, and reports the SNR before/after the filter
%   4. writes hw_noisy.wav and hw_denoised.wav - listen on your laptop
%
% Put the CSV in lms_fpga/matlab and run from that folder.

if nargin < 2, W = 10; end
root = fileparts(fileparts(mfilename('fullpath')));
fs = 8000;

% ---------------- read the CSV ----------------
fid = fopen(csvfile, 'r');
names = strsplit(strtrim(fgetl(fid)), ',');
line2 = strtrim(fgetl(fid));
if strncmpi(line2, 'Radix', 5)
    radix = strsplit(strrep(line2, 'Radix - ', ''), ',');
    first = '';
else
    radix = repmat({'UNSIGNED'}, 1, numel(names));
    first = line2;
end
rows = {};
if ~isempty(first), rows{end+1} = first; end
while true
    l = fgetl(fid);
    if ~ischar(l), break; end
    l = strtrim(l);
    if ~isempty(l), rows{end+1} = l; end %#ok<AGROW>
end
fclose(fid);
cells = cellfun(@(r) strsplit(r, ','), rows, 'UniformOutput', false);
cells = vertcat(cells{:});

col = @(pat) find(~cellfun(@isempty, regexp(names, pat, 'once')), 1);
cd_ = col('dbg_d');  ce = col('dbg_e');  cv = col('dbg_valid');
if isempty(cd_) || isempty(ce)
    error('CSV must contain dbg_d and dbg_e columns. Found: %s', strjoin(names, ', '));
end
d = parse_col(cells(:, cd_), radix{cd_}, W);
e = parse_col(cells(:, ce),  radix{ce},  W);
if ~isempty(cv)                       % keep only rows where a new sample arrived
    v = parse_col(cells(:, cv), radix{cv}, 2);
    if any(v), d = d(v ~= 0); e = e(v ~= 0); end
end
n = numel(d);
fprintf('%d hardware samples (%.2f s of audio)\n', n, n / fs);

df = d / 2^(W-1);
ef = e / 2^(W-1);

% ---------------- noise reduction ----------------
h = floor(n/2) + 1;
red = 10*log10(sum(df(h:end).^2) / sum(ef(h:end).^2));
fprintf('output power is %.1f dB below the input (second half of capture)\n', red);

% ---------------- line up with the clean speech -> SNR ----------------
snr_ok = false;
try
    drom = read_hex(fullfile(root, 'fpga_demo', 'demo_d.hex'), 16);
    drom = floor(drom / 2^(16 - W));            % board truncates 16 -> W bits
    [s, ~] = audioread(fullfile(root, 'results', 'audio', 'clean.wav'));
    s = s(:);
    L = numel(drom);
    k = 0;
    probe = d(1:min(64, n));
    for off = 0:L-1                              % where did the capture start?
        idx = mod(off + (0:numel(probe)-1), L) + 1;
        if isequal(drom(idx), probe), k = off; snr_ok = true; break; end
    end
    if snr_ok
        idx = mod(k + (0:n-1), L) + 1;
        sa = s(idx);
        snr = @(ref, x) 10*log10(sum(ref.^2) / sum((x - ref).^2));
        fprintf('capture starts at sample %d of the audio loop\n', k);
        fprintf('SNR  noisy input : %6.2f dB\n', snr(sa(h:end), df(h:end)));
        fprintf('SNR  FPGA output : %6.2f dB   (improvement %.2f dB)\n', ...
            snr(sa(h:end), ef(h:end)), snr(sa(h:end), ef(h:end)) - snr(sa(h:end), df(h:end)));
    end
catch err
    fprintf('(SNR skipped: %s)\n', err.message);
end
if ~snr_ok, fprintf('(could not line up with clean speech; SNR skipped)\n'); end

% ---------------- WAV files to listen to ----------------
audiowrite('hw_noisy.wav',    max(min(df, 1), -1), fs);
audiowrite('hw_denoised.wav', max(min(ef, 1), -1), fs);
fprintf('wrote hw_noisy.wav and hw_denoised.wav\n');

% ---------------- plots ----------------
t = (0:n-1)' / fs;
figure('Name', 'FPGA hardware output');
subplot(3,1,1); plot(t, df); ylim([-1 1]); grid on;
title('Noisy input d(n) - recorded on the FPGA');
subplot(3,1,2); plot(t, ef); ylim([-1 1]); grid on;
title('LMS output e(n) - recorded on the FPGA');
subplot(3,1,3);
win = 400;
pd = 10*log10(filter(ones(win,1)/win, 1, df.^2) + 1e-12);
pe = 10*log10(filter(ones(win,1)/win, 1, ef.^2) + 1e-12);
if snr_ok
    pr = 10*log10(filter(ones(win,1)/win, 1, (ef - sa).^2) + 1e-12);
    plot(t, pd, t, pe, t, pr); legend('input power', 'output power', 'residual noise');
else
    plot(t, pd, t, pe); legend('input power', 'output power');
end
grid on; xlabel('time (s)'); ylabel('dB');
title('Power over time (filter converging)');
end


function v = parse_col(c, radix, bits)
c = strtrim(c);
if ~isempty(strfind(upper(radix), 'HEX'))
    v = hex2dec(c);
elseif ~isempty(strfind(upper(radix), 'BIN'))
    v = bin2dec(c);
else
    v = str2double(c);
end
if isempty(strfind(upper(radix), 'SIGNED')) || ~isempty(strfind(upper(radix), 'UNSIGNED'))
    neg = v >= 2^(bits-1);              % two's complement
    v(neg) = v(neg) - 2^bits;
end
v = v(:);
end


function v = read_hex(path, bits)
txt = strtrim(fileread(path));
v = hex2dec(regexp(txt, '\s+', 'split')');
neg = v >= 2^(bits-1);
v(neg) = v(neg) - 2^bits;
end
