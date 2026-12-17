<?php
/**
 * halbmotiviert Child-Theme.
 *
 * Farben und Schriften kommen aus theme.json, Layout-Feinheiten aus style.css.
 */

if ( ! defined( 'ABSPATH' ) ) {
	exit;
}

add_action(
	'after_setup_theme',
	static function () {
		add_theme_support( 'woocommerce' );
		// Dieselben Stile im Website-Editor, damit Vorschau und Shop gleich aussehen.
		add_editor_style( 'style.css' );
	}
);

// Block-Themes laden die style.css des Child-Themes nicht von selbst.
add_action(
	'wp_enqueue_scripts',
	static function () {
		$file = get_stylesheet_directory() . '/style.css';
		wp_enqueue_style( 'halbmotiviert', get_stylesheet_uri(), array(), (string) filemtime( $file ) );
	},
	20
);
