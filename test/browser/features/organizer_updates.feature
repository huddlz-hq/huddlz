@organizer_updates_browser
Feature: Writing an update, in a browser
  Scenario: Agreeing leads straight to writing, and a sent update leaves the box
    Given I haven't agreed to have my words checked, and have my huddl open in a browser
    When I agree to have them checked
    Then I can start typing my update
    When I send it
    Then the update is on the huddl's page
    And there's nothing left to send

  Scenario: What I was still writing is there when I come back
    Given I'm writing an update on a huddl's page in my browser
    And my browser loses its connection
    When my browser reconnects
    Then what I was writing is still there
