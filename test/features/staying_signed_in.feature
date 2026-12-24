@async @database @conn
Feature: Staying signed in
  People open huddlz around their huddlz, which may be a month or more apart.
  Signing in once on a browser should last between those visits.

  Background:
    Given a confirmed user exists with email "regular@example.com" and password "Password123!"
    And I sign in on my browser as "regular@example.com" with password "Password123!"

  Scenario: Closing the browser keeps me signed in
    When I close my browser and come back 1 day later
    Then I am still signed in

  Scenario: Coming back months later, still signed in
    When I close my browser and come back 89 days later
    Then I am still signed in

  Scenario: A sign-in ends after ninety days
    When I close my browser and come back 91 days later
    Then I am asked to sign in

  Scenario: Signing out still ends a sign-in early
    When I sign out of my browser
    And I close my browser and come back 1 day later
    Then I am asked to sign in
