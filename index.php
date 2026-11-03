<?php
/**
 * Jamiatussunnah Apps — মূল প্রবেশপথ (Root Entry Point)
 * 
 * ব্রাউজারে সার্ভার আইপি (যেমন: http://192.168.100.119/ বা http://localhost/)
 * লিখলে এটি সরাসরি এডমিন প্যানেল (admin/index.php)-এ পাঠিয়ে দেবে।
 */
header('Location: admin/index.php');
exit;
