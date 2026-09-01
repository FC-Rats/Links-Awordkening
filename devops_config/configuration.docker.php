<?php

$required = ['DB_HOST', 'DB_NAME', 'DB_USER', 'DB_PASS', 'JWT_SECRET', 'JWT_DOMAIN', 'APP_HOST', 'APP_API_URL'];
$missing = array_filter($required, static fn(string $v): bool => getenv($v) === false || getenv($v) === '');

if ($missing !== []) {
    http_response_code(500);
    exit('Configuration incomplete: ' . implode(', ', $missing));
}

$config = [
    'database' => [
        'host'     => getenv('DB_HOST'),
        'db'       => getenv('DB_NAME'),
        'login'    => getenv('DB_USER'),
        'password' => getenv('DB_PASS'),
    ],

    'PHPMailer' => [
        'mailadress'   => getenv('MAIL_ADDRESS'),
        'mailpassword' => getenv('MAIL_PASSWORD'),
    ],

    'links' => [
        'host'   => getenv('APP_HOST'),
        'apiURL' => getenv('APP_API_URL'),
    ],

    'JWT' => [
        'secretKey'  => getenv('JWT_SECRET'),
        'domainName' => getenv('JWT_DOMAIN'),
    ],
];
