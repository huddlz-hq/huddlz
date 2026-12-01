@copy_address_browser
Feature: Adding an address while copying a huddl
  As an organizer copying a huddl
  I want the copy to survive a trip through the new address sheet
  So that a dropped connection does not cost me what I typed

  Scenario: Cancelling a new address and reconnecting keeps the copy
    Given I opened a copy of an in-person huddl as one of its group's organizers
    When I retitle the copy "Pairing, round two"
    And I start adding a new address and cancel
    And my browser loses its connection
    And my browser reconnects
    Then the form is still a copy titled "Pairing, round two"

  Scenario: Saving a new address and reconnecting keeps the copy and the address
    Given I opened a copy of an in-person huddl as one of its group's organizers
    When I retitle the copy "Pairing, round two"
    And I add a new address in Saint Augustine
    Then the copy meets in Saint Augustine
    When my browser loses its connection
    And my browser reconnects
    Then the form is still a copy titled "Pairing, round two"
    And the copy meets in Saint Augustine

  Scenario: The huddl is deleted while a new address is being added
    Given I opened a copy of an in-person huddl as one of its group's organizers
    When I retitle the copy "Pairing, round two"
    And I start adding a new address
    And that huddl is deleted
    And my browser loses its connection
    And my browser reconnects
    Then the form is no longer a copy
    And no field of the form holds anything from that huddl

  @address_removed_recovery
  Scenario: An address removed while my copy reconnects is no longer selected
    Given I opened a copy of an in-person huddl as one of its group's organizers
    When I add a new address in Saint Augustine
    Then the copy meets in Saint Augustine
    When my browser loses its connection
    And the owner removes that address as my form reopens
    And my browser reconnects
    Then I must choose a physical location again

  @unfinished_address_recovery
  Scenario: Reconnecting while writing a new address keeps my words
    Given I opened a copy of an in-person huddl as one of its group's organizers
    When I retitle the copy "Pairing, round two"
    And I choose Saint Augustine for a new address
    And I name it "Courtyard" with directions "Meet at the east gate"
    And my browser loses its connection
    And my browser reconnects
    Then the address sheet still has my name and directions
    And I must choose the place again before I can save the address
    When I cancel the new address
    Then the form is still a copy titled "Pairing, round two"

  @address_removed_edit
  Scenario: Editing a copy after its chosen address is removed asks for a new venue
    Given I opened a copy of an in-person huddl as one of its group's organizers
    When I add a new address in Saint Augustine
    Then the copy meets in Saint Augustine
    When the owner removes the Saint Augustine address
    And I retitle the copy "Pairing, round two"
    Then I must choose a physical location again
    When I try to save this draft without choosing a venue
    Then the group has no draft titled "Pairing, round two"
