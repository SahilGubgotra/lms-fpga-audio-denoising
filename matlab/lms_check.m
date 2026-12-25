function lms_check(variant)
% LMS_CHECK  MATLAB version of the bit-accurate LMS model.
%
%   lms_check            % runs all four variants
%   lms_check('rp_se')   % one variant
%
% For each variant it
%   1. reads the test inputs  vectors/<variant>/u.hex, d.hex
%   2. runs the bit-accurate fixed-point LMS (same arithmetic as the Verilog)
%   3. checks the result against the golden output e_exp.hex  (bit-exact?)
%   4. if the Verilog simulation output e_rtl.hex exists, checks that too
%   5. computes the SNR against results/audio/clean.wav, plots, writes a WAV
%
% Run from the matlab/ folder (MATLAB Online: upload the whole lms_fpga folder,
% open lms_fpga/matlab, and type lms_check in the Command Window).
%
% All arithmetic is exact in double precision: every intermediate value is an
% integer below 2^53, and floor(a / 2^k) is the same as an arithmetic >>> k.

root = fileparts(fileparts(mfilename('fullpath')));

%        name     W  WW FW MU_SH SIGN_ERROR
V = { 'conv',    16, 24, 22, 6, 0;
      'rp',      10, 18, 16, 6, 0;
      'se',      16, 24, 22, 9, 1;
      'rp_se',   10, 18, 16, 9, 1 };
N = 16;

if nargin > 0
    V = V(strcmp(V(:,1), variant), :);
    if isempty(V), error('unknown variant %s', variant); end
end

[s, fs] = audioread(fullfile(root, 'results', 'audio', 'clean.wav'));
s = s(:);
half = floor(numel(s) / 2);
snr = @(ref, x) 10 * log10(sum(ref.^2) / sum((x - ref).^2));

fprintf('%-7s %-10s %-10s %9s %9s\n', 'variant', 'vs golden', 'vs RTL', 'SNR in', 'SNR out');
figure('Name', 'LMS learning curves');
hold on;
names = {};
for i = 1:size(V, 1)
    [name, W, WW, FW, MU, SE] = V{i, :};
    vd = fullfile(root, 'vectors', name);
    u = read_hex(fullfile(vd, 'u.hex'), W);
    d = read_hex(fullfile(vd, 'd.hex'), W);
    e_exp = read_hex(fullfile(vd, 'e_exp.hex'), W);

    [e, ~, w] = lms_fixed(u, d, N, W, WW, FW, MU, SE);

    ok_gold = sprintf('%d diff', sum(e ~= e_exp));
    if isequal(e, e_exp), ok_gold = 'EXACT'; end
    ok_rtl = '(no sim)';
    f_rtl = fullfile(vd, 'e_rtl.hex');
    if exist(f_rtl, 'file')
        e_rtl = read_hex(f_rtl, W);
        ok_rtl = sprintf('%d diff', sum(e_rtl(1:min(end,numel(e))) ~= e(1:numel(e_rtl))));
        if isequal(e_rtl, e), ok_rtl = 'EXACT'; end
    end

    ef = e / 2^(W-1);                       % back to real values
    df = d / 2^(W-1);
    fprintf('%-7s %-10s %-10s %8.2f  %8.2f dB (steady state)\n', name, ok_gold, ok_rtl, ...
        snr(s(half+1:end), df(half+1:end)), snr(s(half+1:end), ef(half+1:end)));

    audiowrite(fullfile(root, 'results', 'audio', ['matlab_' name '.wav']), ...
        max(min(ef, 1), -1), fs);
    r = filter(ones(400,1)/400, 1, (ef - s).^2);
    plot((0:numel(r)-1)/fs, 10*log10(r + 1e-12), 'LineWidth', 1.2);
    names{end+1} = name; %#ok<AGROW>

    if i == size(V, 1)
        fprintf('final weights (%s): %s\n', name, mat2str(w' / 2^FW, 3));
    end
end
xlabel('time (s)'); ylabel('residual noise power (dB)');
title('Learning curves (fixed point)'); legend(names); grid on;

% waveform plot for the last variant
figure('Name', ['Waveforms - ' name]);
t = (0:numel(s)-1) / fs;
subplot(3,1,1); plot(t, s);  title('clean speech s(n)');   ylim([-1 1]);
subplot(3,1,2); plot(t, df); title('noisy input d(n)');    ylim([-1 1]);
subplot(3,1,3); plot(t, ef); title(['LMS output e(n) - ' name]); ylim([-1 1]);
xlabel('time (s)');
end


function [e, y, w] = lms_fixed(u, d, N, W, WW, FW, MU, SE)
% Bit-accurate LMS. u, d: integer-valued column vectors (Q1.(W-1)).
satW  = @(v) min(max(v, -2^(W-1)),  2^(W-1)  - 1);
satWW = @(v) min(max(v, -2^(WW-1)), 2^(WW-1) - 1);
sh_std = 2*(W-1) + MU - FW;     % net right shift of (e*x << FW) >>> (2(W-1)+MU)
sh_se  = (W-1) + MU - FW;       % net right shift of (sgn*x << FW) >>> ((W-1)+MU)
if SE, assert(sh_se >= 0); else, assert(sh_std >= 0); end   % holds for all variants here
ns = numel(u);
w = zeros(N, 1);
x = zeros(N, 1);
e = zeros(ns, 1);
y = zeros(ns, 1);
for n = 1:ns
    x = [u(n); x(1:end-1)];                 % delay line
    acc = sum(w .* x);                      % exact (< 2^53)
    y(n) = satW(floor(acc / 2^FW));
    e(n) = satW(d(n) - y(n));
    if SE
        dw = floor(sign(e(n)) * x / 2^sh_se);
    else
        dw = floor(e(n) * x / 2^sh_std);
    end
    w = satWW(w + dw);
end
end


function v = read_hex(path, bits)
% Read a $readmemh-style file of two's-complement hex numbers.
txt = strtrim(fileread(path));
lines = regexp(txt, '\s+', 'split');
v = hex2dec(lines(:));
neg = v >= 2^(bits-1);
v(neg) = v(neg) - 2^bits;
end
