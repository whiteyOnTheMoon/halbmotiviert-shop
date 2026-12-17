<?php
/**
 * Plugin Name: halbmotiviert E-Mail
 * Description: Einheitlicher Absender für alle Mails und Antworten an die Kontaktadresse.
 * Version: 1.0.0
 */

if ( ! defined( 'ABSPATH' ) ) {
	exit;
}

function halbmotiviert_mail_setting( $name, $fallback = '' ) {
	$value = getenv( $name );
	return ( false === $value || '' === trim( $value ) ) ? $fallback : trim( $value );
}

// Alle Mails von WordPress und Plugins mit derselben Absenderadresse, nicht wordpress@….
add_filter(
	'wp_mail_from',
	static function ( $from ) {
		$configured = halbmotiviert_mail_setting( 'MAIL_FROM' );
		return is_email( $configured ) ? $configured : $from;
	}
);
add_filter(
	'wp_mail_from_name',
	static function ( $name ) {
		return halbmotiviert_mail_setting( 'MAIL_FROM_NAME', $name );
	}
);

// Antworten von Kunden landen in der Kontaktadresse, auch wenn der Absender noreply@ ist.
add_filter(
	'wp_mail',
	static function ( $args ) {
		$reply = halbmotiviert_mail_setting( 'SHOP_EMAIL' );
		if ( ! is_email( $reply ) ) {
			return $args;
		}
		$headers = $args['headers'] ?? array();
		if ( is_string( $headers ) ) {
			$headers = preg_split( "/\r\n|\n/", $headers );
		}
		$headers = array_values( array_filter( (array) $headers, static fn( $h ) => '' !== trim( (string) $h ) ) );
		foreach ( $headers as $header ) {
			if ( 0 === stripos( ltrim( (string) $header ), 'reply-to:' ) ) {
				return $args; // Ein Plugin hat bewusst eine eigene Antwortadresse gesetzt.
			}
		}
		$name      = halbmotiviert_mail_setting( 'MAIL_FROM_NAME', 'halbmotiviert' );
		$headers[] = sprintf( 'Reply-To: %s <%s>', $name, $reply );
		$args['headers'] = $headers;
		return $args;
	}
);
