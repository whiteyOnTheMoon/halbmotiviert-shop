<?php
/**
 * Plugin Name: halbmotiviert Sicherheit
 * Description: Kleine Härtungen, die immer aktiv sind und sich nicht versehentlich abschalten lassen.
 * Version: 1.0.0
 */

if ( ! defined( 'ABSPATH' ) ) {
	exit;
}

// XML-RPC ist ein häufiges Ziel für Passwort-Angriffe und wird nicht gebraucht.
add_filter( 'xmlrpc_enabled', '__return_false' );
add_filter(
	'wp_headers',
	static function ( $headers ) {
		unset( $headers['X-Pingback'] );
		$headers['X-Content-Type-Options'] = 'nosniff';
		$headers['Referrer-Policy']        = 'strict-origin-when-cross-origin';
		$headers['X-Frame-Options']        = 'SAMEORIGIN';
		return $headers;
	}
);

// WordPress-Version nicht verraten.
remove_action( 'wp_head', 'wp_generator' );
add_filter( 'the_generator', '__return_empty_string' );

// Benutzernamen nicht über ?author=1 oder die REST-Schnittstelle preisgeben.
add_action(
	'template_redirect',
	static function () {
		if ( ! is_admin() && isset( $_GET['author'] ) ) {
			wp_safe_redirect( home_url( '/' ), 301 );
			exit;
		}
	}
);
add_filter(
	'rest_endpoints',
	static function ( $endpoints ) {
		if ( ! is_user_logged_in() ) {
			unset( $endpoints['/wp/v2/users'], $endpoints['/wp/v2/users/(?P<id>[\d]+)'] );
		}
		return $endpoints;
	}
);

// Keine Hinweise darauf, ob Benutzername oder Passwort falsch war.
add_filter(
	'login_errors',
	static function () {
		return __( 'Anmeldung fehlgeschlagen.', 'halbmotiviert' );
	}
);
