<?php
/**
 * halbmotiviert Child-Theme.
 *
 * Aussehen kommt aus theme.json. Hier nur, was sich dort nicht einstellen lässt.
 */

if ( ! defined( 'ABSPATH' ) ) {
	exit;
}

add_action(
	'after_setup_theme',
	static function () {
		add_theme_support( 'woocommerce' );
	}
);
