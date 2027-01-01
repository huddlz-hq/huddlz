@browser_smoke @preferences_browser
Feature: Notification preferences in a browser
  Scenario: A save that fails puts the switch back
    Given I have opened my notification preferences in a browser
    And my account has been removed underneath the page
    When I flip "Confirmation when I RSVP to a huddl" off
    Then the row says the change could not be saved
    And "Confirmation when I RSVP to a huddl" is shown as on
    When I flip "Confirmation when I RSVP to a huddl" off
    Then the row says the change could not be saved
    And "Confirmation when I RSVP to a huddl" is shown as on
    And the preference switch keeps keyboard focus

  Scenario: A choice made elsewhere stays made when an open page reconnects
    Given I have opened my notification preferences in a browser
    And my browser loses its connection
    And I turn off "A huddl I'm going to or waiting for was updated" on another device
    When my browser reconnects
    Then "A huddl I'm going to or waiting for was updated" is shown as off
    And I still don't get "A huddl I'm going to or waiting for was updated"
