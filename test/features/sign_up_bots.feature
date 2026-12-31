@database @conn @sign_up_bots
Feature: Keeping bots from signing up
  As someone who uses huddlz
  I want bots turned away when they try to create accounts
  So that the people here are real and huddlz's emails keep arriving

  Scenario: A person signs up
    Given sign-ups are checked for bots
    And the check takes me for a person
    When I sign up as "person+bots@example.com"
    Then I should be signed in

  Scenario: Someone taken for a bot can try again
    Given sign-ups are checked for bots
    And the check takes me for a bot
    When I sign up as "mistaken+bots@example.com"
    Then I should see "We couldn't tell that you're a person."
    And there should be no account for "mistaken+bots@example.com"
    Given the check takes me for a person
    When I click "Create account"
    Then I should be signed in

  Scenario: A bot that goes around the sign-up page is turned away
    Given sign-ups are checked for bots
    When a bot signs up as "around+bots@example.com" without opening the sign-up page
    Then there should be no account for "around+bots@example.com"

  Scenario: People can still sign up while the check is out of order
    Given sign-ups are checked for bots
    And the check is out of order
    When I sign up as "outage+bots@example.com"
    Then I should be signed in

  Scenario: Someone signs up in the iPhone app, which has no check
    Given sign-ups are checked for bots
    When I sign up in the app as "phone+bots@example.com"
    Then there should be an account for "phone+bots@example.com"

  Scenario: Failed tries only make the person trying wait
    Given sign-ups are limited
    And sign-ups are checked for bots
    And the check takes me for a bot
    When I sign up on the library's Wi-Fi as "eager+bots@example.com"
    And I click "Create account" 5 more times
    Then I should see "Too many tries. Wait a minute, then try again."
    Given the check takes me for a person
    When 20 other people sign up on the library's Wi-Fi today
    Then there should be an account for "reader-20+bots@example.com"

  Scenario: One network can only create so many accounts a day
    Given 20 people signed up on the library's Wi-Fi today
    When I sign up on the library's Wi-Fi as "late+bots@example.com"
    Then I should see "Too many sign-ups from your network."
    And there should be no account for "late+bots@example.com"
    When I sign up in the app on the library's Wi-Fi as "later+bots@example.com"
    Then the app should say there have been too many requests
    And there should be no account for "later+bots@example.com"
    When I sign up at home as "late+bots@example.com"
    Then I should be signed in
