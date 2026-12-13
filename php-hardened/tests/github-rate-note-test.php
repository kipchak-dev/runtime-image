<?php

declare(strict_types=1);

require __DIR__ . '/../github-rate-note.php';

$fail = 0;
function check(string $name, bool $ok): void
{
    global $fail;
    echo ($ok ? 'ok   ' : 'FAIL ') . $name . "\n";
    $fail += $ok ? 0 : 1;
}

$now = static fn (): int => 1000;
$body = json_encode(['resources' => ['core' => ['limit' => 1000, 'remaining' => 12, 'reset' => 1900], 'search' => ['limit' => 30, 'remaining' => 30, 'reset' => 1060]]]);
$seen = [];
$line = kipchak_github_rate_note('before', 'https://x.test/', 'SECRETTOKEN', static function (string $url, array $h) use ($body, &$seen): array {
    $seen = [$url, $h];
    return [200, $body];
}, $now);
check('T1 counts and reset are printed', str_contains($line, 'core 12 of 1000 left, resets in 900 s') && str_contains($line, 'search 30 of 30 left, resets in 60 s'));
check('T2 the request is /rate_limit with the token in a header', $seen[0] === 'https://x.test/rate_limit' && in_array('Authorization: Bearer SECRETTOKEN', $seen[1], true));
check('T3 the token is never in the line', !str_contains($line, 'SECRETTOKEN'));
check('T4 says with the token', str_contains($line, 'with the token'));

$none = kipchak_github_rate_note('after', 'https://x.test', null, static fn (): array => [403, '{"message":"x"}'], $now);
check('T5 unreadable answer is said in words with the status', str_contains($none, 'could not be read without a token (HTTP status 403)'));
$empty = kipchak_github_rate_note('after', 'https://x.test', 'T', static fn (): array => [0, ''], $now);
check('T6 no answer at all does not throw', str_contains($empty, 'HTTP status 0'));
$past = kipchak_github_rate_note('l', 'https://x.test', 'T', static fn (): array => [200, json_encode(['resources' => ['core' => ['limit' => 5, 'remaining' => 0, 'reset' => 10]]])], $now);
check('T7 a reset in the past reads 0 s', str_contains($past, 'core 0 of 5 left, resets in 0 s') && !str_contains($past, 'search'));

exit($fail === 0 ? 0 : 1);
