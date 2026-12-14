<?php

declare(strict_types=1);

require __DIR__ . '/../github-probe.php';

$fail = 0;
function check(string $name, bool $ok): void
{
    global $fail;
    echo ($ok ? 'ok   ' : 'FAIL ') . $name . "\n";
    $fail += $ok ? 0 : 1;
}

$url = 'https://api.github.com/repos/confluentinc/librdkafka/releases/latest';
$seen = [];
$limited = static function (string $u, array $h) use (&$seen): array {
    $seen = [$u, $h];
    return [403, ['HTTP/2 403', 'Retry-After: 60', 'x-ratelimit-limit: 5000', 'X-RateLimit-Remaining: 0', 'x-ratelimit-reset: 1797240000', 'content-type: application/json'], '{"message":"You have exceeded a secondary rate limit.","documentation_url":"x"}'];
};
$line = kipchak_github_probe($url, 'SECRETTOKEN', $limited);
check('T1 the status, Retry-After and every x-ratelimit header are printed with their values', str_contains($line, 'HTTP status 403') && str_contains($line, 'retry-after: 60') && str_contains($line, 'x-ratelimit-limit: 5000') && str_contains($line, 'x-ratelimit-remaining: 0') && str_contains($line, 'x-ratelimit-reset: 1797240000'));
check('T2 other headers are not printed', !str_contains($line, 'content-type'));
check('T3 the token is never in the line', !str_contains($line, 'SECRETTOKEN'));
check('T4 the request carried the token in a header, and the line says so', in_array('Authorization: Bearer SECRETTOKEN', $seen[1], true) && str_contains($line, 'Authorization header sent: yes'));
check('T5 GitHub\'s own message is shown', str_contains($line, 'secondary rate limit'));
$none = kipchak_github_probe($url, null, $limited);
check('T6 without a token no Authorization header is sent, and the line says no', !array_filter($seen[1], static fn (string $h): bool => str_starts_with($h, 'Authorization')) && str_contains($none, 'Authorization header sent: no'));
$other = 0;
$line = kipchak_github_probe('https://example.test/x', 'SECRETTOKEN', static function () use (&$other): array { $other++; return [200, [], '']; });
check('T7 an address that is not api.github.com is not asked, so the token goes nowhere else', $other === 0 && str_contains($line, 'not made'));
$line = kipchak_github_probe('https://api.github.com.evil.test/x', 'SECRETTOKEN', static function () use (&$other): array { $other++; return [200, [], '']; });
check('T8 a lookalike host is not asked', $other === 0);
$quiet = kipchak_github_probe($url, 'T', static fn (): array => [200, ['HTTP/2 200'], '{}']);
check('T9 an answer without limit headers says so', str_contains($quiet, 'HTTP status 200') && str_contains($quiet, 'no retry-after or x-ratelimit header'));
$silent = kipchak_github_probe($url, 'T', static fn (): array => [0, [], '']);
check('T10 no answer is said in words and does not throw', str_contains($silent, 'no answer within 20 s'));

exit($fail === 0 ? 0 : 1);
