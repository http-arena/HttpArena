<?php

namespace HttpArena;


use function fclose;
use function fread;
use function fwrite;
use function getenv;
use function is_readable;
use function max;
use function microtime;
use function min;
use function proc_close;
use function proc_open;
use function shell_exec;
use function str_ends_with;
use function stream_context_create;
use function stream_get_contents;
use function stream_set_timeout;
use function stream_socket_client;
use function strlen;
use function substr;
use function unpack;
use function usleep;
use RuntimeException;

use Bootgly\API\Endpoints\Server\Modes;
use Bootgly\API\Projects\Project;
use Bootgly\WPI\Modules\HTTP\Protocols;
use Bootgly\WPI\Nodes\HTTP_Server_CLI;
use Bootgly\WPI\Nodes\HTTP_Server_CLI\Configs as ServerConfigs;
use Bootgly\WPI\Nodes\HTTP_Server_CLI\Events;
use Bootgly\WPI\Nodes\HTTP_Server_CLI\Response\Configs as ResponseConfigs;
use Bootgly\WPI\Nodes\HTTP_Server_CLI\Response\Resources\Database;


return new Project(
   name: 'HttpArena',
   description: 'Bootgly HTTP Server CLI entry of the HttpArena benchmark',
   version: '1.0.0',
   author: 'Bootgly',
   exportable: false,

   boot: function (array $arguments = [], array $options = []): void {
      // ! The certificate pair HttpArena mounts for the TLS profiles
      $certificate = '/certs/server.crt';
      $key = '/certs/server.key';
      // # `HTTPARENA_PORT` selects the instance: 8081 HTTPS HTTP/1.1, 8443 HTTPS HTTP/2, 8082 h2c; unset, plain :8080
      $port = (int) (getenv('HTTPARENA_PORT') ?: 8080);

      // ? The plain instance launches the others as daemons — the HTTPS ones only when the pair is mounted
      if ($port === 8080) {
         $siblings = is_readable($certificate) && is_readable($key) ? [8081, 8443, 8082] : [8082];

         foreach ($siblings as $sibling) {
            $Process = proc_open(
               ['bootgly', 'project', 'HttpArena', 'start'],
               [],
               $pipes,
               null,
               ['HTTPARENA_PORT' => (string) $sibling] + getenv()
            );
            if ($Process !== false) {
               proc_close($Process);
            }
         }

         // ? Every sibling must answer before the plain instance starts: a missing listener fails the container loudly
         $Context = stream_context_create(['ssl' => ['verify_peer' => false, 'verify_peer_name' => false]]);
         foreach ($siblings as $sibling) {
            $scheme = $sibling === 8082 ? 'tcp' : 'tls';
            $deadline = microtime(true) + 10;
            $answered = false;
            $reason = 'no connection';

            // @@ For 10 seconds at most: `GET /baseline2?a=1&b=2` answered with `3` proves this project serves the port
            while ($answered === false && ($remaining = $deadline - microtime(true)) > 0) {
               $Socket = @stream_socket_client("{$scheme}://127.0.0.1:{$sibling}", $code, $error, min(1.0, $remaining), context: $Context);
               if ($Socket !== false) {
                  // ! Every read waits only for what is left of the deadline
                  $wait = min(2.0, max(0.001, $deadline - microtime(true)));
                  stream_set_timeout($Socket, (int) $wait, (int) (($wait - (int) $wait) * 1_000_000));

                  if ($sibling === 8082) {
                     // # :8082 runs Protocols::HTTP2 — probe with h2c prior knowledge (preface + empty SETTINGS + HEADERS)
                     @fwrite(
                        $Socket,
                        "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
                        . "\x00\x00\x00\x04\x00\x00\x00\x00\x00"
                        . "\x00\x00\x21\x01\x05\x00\x00\x00\x01"
                        . "\x82\x86\x04\x12/baseline2?a=1&b=2\x01\x09localhost"
                     );
                     $buffer = '';
                     $body = '';
                     $received = false;
                     $ended = false;
                     while ($ended === false) {
                        $chunk = @fread($Socket, 4096);
                        if ($chunk === false || $chunk === '') {
                           break;
                        }
                        $received = true;
                        $buffer .= $chunk;

                        while (strlen($buffer) >= 9) {
                           /** @var array{len: int, type: int, flags: int, stream: int} $frame */
                           $frame = unpack('Nlen/Ctype/Cflags/Nstream', "\x00" . substr($buffer, 0, 9));
                           $length = $frame['len'];
                           if (strlen($buffer) < 9 + $length) {
                              break;
                           }

                           $payload = substr($buffer, 9, $length);
                           $buffer = substr($buffer, 9 + $length);
                           $type = $frame['type'];
                           $stream = $frame['stream'] & 0x7FFFFFFF;

                           if ($type === 0x00 && $stream === 1) {
                              $body .= $payload;
                              if (($frame['flags'] & 0x01) !== 0) {
                                 $ended = true;
                                 break;
                              }
                           }
                           else if (
                              $type === 0x03
                              || $type === 0x07
                              || ($type === 0x01 && $stream === 1 && ($frame['flags'] & 0x01) !== 0)
                           ) {
                              $ended = true;
                              break;
                           }
                        }
                     }
                     fclose($Socket);

                     $answered = $body === '3';
                     $reason = $received === false ? 'no response' : 'unexpected response';
                  }
                  else {
                     @fwrite($Socket, "GET /baseline2?a=1&b=2 HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n");
                     $response = (string) @stream_get_contents($Socket);
                     fclose($Socket);

                     $answered = str_ends_with($response, "\r\n\r\n3");
                     $reason = $response === '' ? 'no response' : 'unexpected response';
                  }
               }
               else {
                  $reason = $error !== '' ? $error : "connection error {$code}";
               }

               if ($answered === false) {
                  usleep(100_000);
               }
            }

            if ($answered === false) {
               throw new RuntimeException("HttpArena: the :{$sibling} instance did not answer within 10 seconds ({$reason})");
            }
         }
      }

      // # `start -f` keeps the server in the foreground, as a container needs
      $Server = new HTTP_Server_CLI(isset($options['f']) ? Modes::Foreground : Modes::Daemon);

      $Server
         ->configure(
            new ServerConfigs(
               host: '0.0.0.0',
               port: $port,
               // # One worker per available core
               workers: max(1, (int) shell_exec('nproc')),
               protocols: match ($port) {
                  // # HTTP/1.1 only on :8081
                  8081 => Protocols::HTTP1,
                  // # HTTP/2 only on :8082 (h2c): invalid prefaces answer GOAWAY(PROTOCOL_ERROR)
                  8082 => Protocols::HTTP2,
                  // # :8080 (cleartext) and :8443 (TLS ALPN h2, http/1.1) keep auto negotiation
                  default => Protocols::Auto,
               },
               secure: match ($port) {
                  // # HTTP/1.1 only on :8081
                  8081 => [
                     'local_cert' => $certificate,
                     'local_pk' => $key,
                     'verify_peer' => false,
                     'alpn_protocols' => 'http/1.1',
                  ],
                  // # :8443 keeps the server's ALPN default (h2, http/1.1)
                  8443 => [
                     'local_cert' => $certificate,
                     'local_pk' => $key,
                     'verify_peer' => false,
                  ],
                  // # :8080 (HTTP/1.1 + prior-knowledge h2c) and :8082 (h2c only) are cleartext
                  default => null,
               },
            ),
            new ResponseConfigs(
               Resources: ['Database' => Database::provide(__DIR__ . '/configs/')]
            )
         )
         ->on(Events::RequestReceived, require __DIR__ . '/router/HttpArena.SAPI.php')
         ->start();
   }
);
