<?php

declare(strict_types=1);

/**
 * One direct request to the GitHub address a failed lookup named, to read why it failed (K-REG-8, amendment 2, step A2).
 * static-php-cli prints only "Failed to get GitHub latest release for X from <address>", with no HTTP status. This asks the same
 * address once, with the build's token in a request header (never on a command line), and prints: the HTTP status, the
 * Retry-After header and every x-ratelimit-* header (names and values), the first words of GitHub's own message, and
 * whether an Authorization header was sent, yes or no. It never prints the token. Only an address of api.github.com is
 * asked, so that the token goes nowhere else. It asks once, with a 20 s limit, and never stops the build.
 *
 * @param callable(string, array<int, string>): array{0: int, 1: array<int, string>, 2: string}|null $fetch for the tests:
 *        url and request headers in; HTTP status, response header lines and body out
 */
function kipchak_github_probe(string $url, ?string $token, ?callable $fetch = null): string
{
    if (preg_match('#^https://api\.github\.com/[A-Za-z0-9._~:/?&=%+,@-]*$#', $url) !== 1) {
        return 'probe: not made, the address is not one of api.github.com.';
    }
    $sent = $token !== null && $token !== '';
    $request = ['User-Agent: kipchak-runtime-build', 'Accept: application/vnd.github+json'];
    if ($sent) {
        $request[] = 'Authorization: Bearer ' . $token;
    }
    $fetch ??= static function (string $url, array $request): array {
        $context = stream_context_create(['http' => ['timeout' => 20, 'ignore_errors' => true, 'header' => implode("\r\n", $request) . "\r\n"]]);
        $body = @file_get_contents($url, false, $context);
        $status = 0;
        $lines = [];
        foreach ($http_response_header ?? [] as $line) {
            if (preg_match('#^HTTP/\S+ (\d{3})#', $line, $m) === 1) {
                $status = (int) $m[1];
            }
            $lines[] = $line;
        }
        return [$status, $lines, is_string($body) ? $body : ''];
    };
    [$status, $lines, $body] = $fetch($url, $request);
    $seen = [];
    foreach ($lines as $line) {
        if (preg_match('#^(retry-after|x-ratelimit-[a-z-]+):\s*(.*)$#i', trim($line), $m) === 1) {
            $seen[] = strtolower($m[1]) . ': ' . trim($m[2]);
        }
    }
    $data = json_decode($body, true);
    $message = is_array($data) && is_string($data['message'] ?? null) ? ' GitHub says: "' . substr(preg_replace('/\s+/', ' ', $data['message']) ?? '', 0, 160) . '".' : '';
    if ($status === 0) {
        return sprintf('probe of %s: no answer within 20 s. Authorization header sent: %s.', $url, $sent ? 'yes' : 'no');
    }
    return sprintf(
        'probe of %s: HTTP status %d; %s. Authorization header sent: %s.%s',
        $url,
        $status,
        $seen === [] ? 'no retry-after or x-ratelimit header' : implode('; ', $seen),
        $sent ? 'yes' : 'no',
        $message,
    );
}

if (PHP_SAPI === 'cli' && isset($argv[1]) && realpath($argv[0] ?? '') === __FILE__) {
    $token = getenv('GITHUB_TOKEN');
    echo kipchak_github_probe($argv[1], is_string($token) ? $token : null), "\n";
}
