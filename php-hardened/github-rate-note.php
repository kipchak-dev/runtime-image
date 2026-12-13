<?php

declare(strict_types=1);

/**
 * One log line with GitHub's API allowance as the build's own token sees it, for the sources comparison (K-REG-8). It
 * reads /rate_limit, which does not count against the allowance, and prints only counts and times: the limit, what is
 * left and when it resets, for the core and the search allowance. It never prints the token, which goes in a request
 * header and not on a command line. An unreadable answer is said in words and never stops the build.
 *
 * @param callable(string, array<int, string>): array{0: int, 1: string}|null $fetch for the tests: url and headers in,
 *                                                                           HTTP status and body out
 */
function kipchak_github_rate_note(string $label, string $api, ?string $token, ?callable $fetch = null, ?callable $now = null): string
{
    $now ??= 'time';
    $headers = ['User-Agent: kipchak-runtime-build', 'Accept: application/vnd.github+json'];
    if ($token !== null && $token !== '') {
        $headers[] = 'Authorization: Bearer ' . $token;
    }
    $fetch ??= static function (string $url, array $headers): array {
        $context = stream_context_create(['http' => ['timeout' => 30, 'ignore_errors' => true, 'header' => implode("\r\n", $headers) . "\r\n"]]);
        $body = @file_get_contents($url, false, $context);
        $status = 0;
        foreach ($http_response_header ?? [] as $line) {
            if (preg_match('#^HTTP/\S+ (\d{3})#', $line, $m) === 1) {
                $status = (int) $m[1];
            }
        }
        return [$status, is_string($body) ? $body : ''];
    };
    [$status, $body] = $fetch(rtrim($api, '/') . '/rate_limit', $headers);
    $data = json_decode($body, true);
    $parts = [];
    foreach (['core', 'search'] as $name) {
        $r = is_array($data) ? ($data['resources'][$name] ?? null) : null;
        if (is_array($r) && is_int($r['limit'] ?? null) && is_int($r['remaining'] ?? null) && is_int($r['reset'] ?? null)) {
            $parts[] = sprintf('%s %d of %d left, resets in %d s', $name, $r['remaining'], $r['limit'], max(0, $r['reset'] - $now()));
        }
    }
    $auth = ($token !== null && $token !== '') ? 'with the token' : 'without a token';
    if ($parts === []) {
        return sprintf('%s: the GitHub allowance could not be read %s (HTTP status %d).', $label, $auth, $status);
    }
    return sprintf('%s: GitHub allowance %s (%s).', $label, $auth, implode('; ', $parts));
}

if (PHP_SAPI === 'cli' && isset($argv[1]) && realpath($argv[0] ?? '') === __FILE__) {
    $token = getenv('GITHUB_TOKEN');
    echo kipchak_github_rate_note($argv[1], 'https://api.github.com', is_string($token) ? $token : null), "\n";
}
