<?php
declare(strict_types=1);

namespace Yarrow;

final class ParseError extends \RuntimeException
{
    public function __construct(string $message, public readonly int $yamlLine = 0, public readonly int $yamlColumn = 0)
    {
        parent::__construct($message);
    }
}
