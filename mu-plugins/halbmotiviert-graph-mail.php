<?php
/**
 * Plugin Name: halbmotiviert Mailversand über Microsoft 365
 * Description: Verschickt alle WordPress- und WooCommerce-Mails über Microsoft Graph (App-Anmeldung, ohne SMTP und ohne Postfach-Passwort). Funktioniert mit freigegebenen Postfächern.
 * Version: 1.0.0
 *
 * Zugangsdaten kommen aus der .env: M365_TENANT_ID, M365_CLIENT_ID, M365_CLIENT_SECRET, Absender MAIL_FROM.
 * Solange eine davon fehlt, verschickt WordPress Mails wie bisher.
 */

if ( ! defined( 'ABSPATH' ) ) {
	exit;
}

const HALBMOTIVIERT_GRAPH_MAX_BYTES = 2900 * 1024; // Graph nimmt höchstens 4 MB pro Anfrage, Anhänge wachsen durch Base64 um ein Drittel.

function halbmotiviert_graph_config() {
	$config = array(
		'tenant' => trim( (string) getenv( 'M365_TENANT_ID' ) ),
		'client' => trim( (string) getenv( 'M365_CLIENT_ID' ) ),
		'secret' => trim( (string) getenv( 'M365_CLIENT_SECRET' ) ),
		'sender' => trim( (string) getenv( 'MAIL_FROM' ) ),
	);
	foreach ( $config as $value ) {
		if ( '' === $value ) {
			return null;
		}
	}
	return is_email( $config['sender'] ) ? $config : null;
}

/** "Name <mail@x.de>" oder "mail@x.de" → Graph-Empfänger. Kommas in Listen werden getrennt. */
function halbmotiviert_graph_recipients( $list ) {
	if ( ! is_array( $list ) ) {
		$list = '' === trim( (string) $list ) ? array() : explode( ',', (string) $list );
	}
	$out = array();
	foreach ( $list as $entry ) {
		$entry = trim( (string) $entry );
		if ( '' === $entry ) {
			continue;
		}
		$name = '';
		if ( preg_match( '/^(.*)<\s*([^>]+)\s*>\s*$/', $entry, $m ) ) {
			$name  = trim( $m[1], " \t\"'" );
			$entry = trim( $m[2] );
		}
		if ( ! is_email( $entry ) ) {
			continue;
		}
		$address = array( 'address' => $entry );
		if ( '' !== $name ) {
			$address['name'] = $name;
		}
		$out[] = array( 'emailAddress' => $address );
	}
	return $out;
}

/** Baut die Graph-Nachricht aus den Argumenten von wp_mail(). Gibt WP_Error bei ungültigen Daten. */
function halbmotiviert_graph_message( array $atts ) {
	$headers = $atts['headers'] ?? array();
	if ( ! is_array( $headers ) ) {
		$headers = preg_split( "/\r\n|\n/", (string) $headers );
	}

	$content_type = 'text/plain';
	$cc           = array();
	$bcc          = array();
	$reply_to     = array();
	foreach ( $headers as $header ) {
		if ( false === strpos( (string) $header, ':' ) ) {
			continue;
		}
		list( $name, $value ) = array_map( 'trim', explode( ':', (string) $header, 2 ) );
		switch ( strtolower( $name ) ) {
			case 'content-type':
				$content_type = strtolower( trim( explode( ';', $value )[0] ) );
				break;
			case 'cc':
				$cc = array_merge( $cc, explode( ',', $value ) );
				break;
			case 'bcc':
				$bcc = array_merge( $bcc, explode( ',', $value ) );
				break;
			case 'reply-to':
				$reply_to = array_merge( $reply_to, explode( ',', $value ) );
				break;
		}
	}
	$content_type = apply_filters( 'wp_mail_content_type', $content_type );

	$to = halbmotiviert_graph_recipients( $atts['to'] ?? array() );
	if ( ! $to ) {
		return new WP_Error( 'wp_mail_failed', 'Keine gültige Empfängeradresse.' );
	}

	$message = array(
		'subject'      => (string) ( $atts['subject'] ?? '' ),
		'body'         => array(
			'contentType' => 'text/html' === $content_type ? 'HTML' : 'Text',
			'content'     => (string) ( $atts['message'] ?? '' ),
		),
		'toRecipients' => $to,
	);
	if ( $cc ) {
		$message['ccRecipients'] = halbmotiviert_graph_recipients( $cc );
	}
	if ( $bcc ) {
		$message['bccRecipients'] = halbmotiviert_graph_recipients( $bcc );
	}
	if ( $reply_to ) {
		$message['replyTo'] = halbmotiviert_graph_recipients( $reply_to );
	}

	$attachments = $atts['attachments'] ?? array();
	if ( ! is_array( $attachments ) ) {
		$attachments = '' === trim( (string) $attachments ) ? array() : explode( "\n", str_replace( "\r\n", "\n", (string) $attachments ) );
	}
	$total = 0;
	foreach ( $attachments as $key => $path ) {
		$path = trim( (string) $path );
		if ( '' === $path ) {
			continue;
		}
		if ( ! is_readable( $path ) ) {
			return new WP_Error( 'wp_mail_failed', 'Anhang nicht lesbar: ' . basename( $path ) );
		}
		$total += filesize( $path );
		if ( $total > HALBMOTIVIERT_GRAPH_MAX_BYTES ) {
			return new WP_Error( 'wp_mail_failed', 'Anhänge sind zusammen größer als 2,9 MB.' );
		}
		$type = function_exists( 'mime_content_type' ) ? mime_content_type( $path ) : false;
		$message['attachments'][] = array(
			'@odata.type'  => '#microsoft.graph.fileAttachment',
			'name'         => is_string( $key ) ? $key : basename( $path ),
			'contentType'  => $type ? $type : 'application/octet-stream',
			'contentBytes' => base64_encode( (string) file_get_contents( $path ) ),
		);
	}

	return $message;
}

function halbmotiviert_graph_token( array $config, $force = false ) {
	$cache_key = 'hm_graph_token_' . md5( $config['tenant'] . $config['client'] . $config['secret'] );
	if ( ! $force ) {
		$cached = get_transient( $cache_key );
		if ( $cached ) {
			return $cached;
		}
	}

	$response = wp_remote_post(
		'https://login.microsoftonline.com/' . rawurlencode( $config['tenant'] ) . '/oauth2/v2.0/token',
		array(
			'timeout' => 15,
			'body'    => array(
				'grant_type'    => 'client_credentials',
				'client_id'     => $config['client'],
				'client_secret' => $config['secret'],
				'scope'         => 'https://graph.microsoft.com/.default',
			),
		)
	);
	if ( is_wp_error( $response ) ) {
		return new WP_Error( 'wp_mail_failed', 'Microsoft-Anmeldung nicht erreichbar: ' . $response->get_error_message() );
	}
	$data = json_decode( wp_remote_retrieve_body( $response ), true );
	if ( empty( $data['access_token'] ) ) {
		$reason = $data['error_description'] ?? ( 'HTTP ' . wp_remote_retrieve_response_code( $response ) );
		return new WP_Error( 'wp_mail_failed', 'Microsoft-Anmeldung fehlgeschlagen: ' . strtok( (string) $reason, "\r\n" ) );
	}
	set_transient( $cache_key, $data['access_token'], max( 60, (int) ( $data['expires_in'] ?? 3600 ) - 120 ) );
	return $data['access_token'];
}

function halbmotiviert_graph_send( array $config, array $message ) {
	$url  = 'https://graph.microsoft.com/v1.0/users/' . rawurlencode( $config['sender'] ) . '/sendMail';
	$body = wp_json_encode( array( 'message' => $message, 'saveToSentItems' => true ) );

	for ( $attempt = 0; $attempt < 2; $attempt++ ) {
		$token = halbmotiviert_graph_token( $config, $attempt > 0 );
		if ( is_wp_error( $token ) ) {
			return $token;
		}
		$response = wp_remote_post(
			$url,
			array(
				'timeout' => 30,
				'headers' => array(
					'Authorization' => 'Bearer ' . $token,
					'Content-Type'  => 'application/json',
				),
				'body'    => $body,
			)
		);
		if ( is_wp_error( $response ) ) {
			return new WP_Error( 'wp_mail_failed', 'Microsoft Graph nicht erreichbar: ' . $response->get_error_message() );
		}
		$code = (int) wp_remote_retrieve_response_code( $response );
		if ( 202 === $code ) {
			return true;
		}
		if ( 401 === $code && 0 === $attempt ) {
			continue; // Token abgelaufen oder widerrufen: einmal neu holen.
		}
		$data   = json_decode( wp_remote_retrieve_body( $response ), true );
		$reason = $data['error']['code'] ?? '';
		$detail = $data['error']['message'] ?? '';
		return new WP_Error( 'wp_mail_failed', trim( "Microsoft Graph HTTP $code $reason: $detail" ) );
	}
	return new WP_Error( 'wp_mail_failed', 'Microsoft Graph: Anmeldung abgelehnt.' );
}

// Übernimmt den Versand, bevor WordPress PHPMailer startet. Die Filter "wp_mail" (z. B. Reply-To) sind da schon gelaufen.
add_filter(
	'pre_wp_mail',
	static function ( $result, $atts ) {
		if ( null !== $result ) {
			return $result;
		}
		$config = halbmotiviert_graph_config();
		if ( ! $config ) {
			return null;
		}

		$message = halbmotiviert_graph_message( $atts );
		$sent    = is_wp_error( $message ) ? $message : halbmotiviert_graph_send( $config, $message );

		if ( is_wp_error( $sent ) ) {
			$sent->add_data( $atts, 'wp_mail_failed' );
			error_log( '[halbmotiviert-mail] ' . $sent->get_error_message() . ' | Betreff: ' . ( $atts['subject'] ?? '' ) );
			do_action( 'wp_mail_failed', $sent );
			return false;
		}
		do_action( 'wp_mail_succeeded', $atts );
		return true;
	},
	10,
	2
);

if ( defined( 'WP_CLI' ) && WP_CLI ) {
	/**
	 * Testmail über Microsoft 365 schicken: wp halbmotiviert-mail test empfaenger@example.com
	 */
	WP_CLI::add_command(
		'halbmotiviert-mail test',
		static function ( $args ) {
			$to = $args[0] ?? '';
			if ( ! is_email( $to ) ) {
				WP_CLI::error( 'Bitte eine Empfängeradresse angeben.' );
			}
			$config = halbmotiviert_graph_config();
			if ( ! $config ) {
				WP_CLI::error( 'M365_TENANT_ID, M365_CLIENT_ID, M365_CLIENT_SECRET oder MAIL_FROM fehlt in der .env.' );
			}
			WP_CLI::log( 'Absender: ' . $config['sender'] );
			$error = null;
			$catch = static function ( $e ) use ( &$error ) {
				$error = $e;
			};
			add_action( 'wp_mail_failed', $catch );
			$ok = wp_mail(
				$to,
				'Testmail von halbmotiviert',
				'<p>Wenn du das liest, läuft der Mailversand des Shops über Microsoft 365.</p><p>Antworte auf diese Mail, um die Antwortadresse zu prüfen.</p>',
				array( 'Content-Type: text/html; charset=UTF-8' )
			);
			if ( $ok ) {
				WP_CLI::success( "Gesendet an $to. Prüfe auch den Spam-Ordner und im Original SPF, DKIM und DMARC." );
			} else {
				WP_CLI::error( $error instanceof WP_Error ? $error->get_error_message() : 'Versand fehlgeschlagen.' );
			}
		}
	);
}
