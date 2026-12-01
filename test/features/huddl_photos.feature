@async @database @conn @huddl_photos
Feature: Shared memories after a huddl
  @picture_access
  Scenario: A private gallery photograph follows the viewer's current access
    Given I attend a finished private huddl with a shared photograph
    When I open the photograph and its small preview
    Then I receive both images for my private use
    When the owner removes me from the group
    Then my saved photograph links are unavailable
    And visitors outside the group cannot open the photograph
    When the owner removes the photograph
    Then the owner's saved photograph links are unavailable

  Scenario: A creator awaiting email confirmation can browse shared photos
    Given a completed huddl with two shared photos
    When the creator opens the gallery with an unconfirmed address
    Then the creator can view the shared photos
    But the gallery offers no way to upload or delete photos

  Scenario: A removed photo disappears from another open gallery
    Given a completed huddl with two shared photos
    When I open its gallery in two tabs and remove a photo in one
    Then the other gallery no longer offers the removed photo

  Scenario: A storage failure leaves the gallery usable
    Given a completed huddl with two shared photos
    And one photo cannot currently be removed from storage
    When I try to remove that photo
    Then I see that deletion failed and can still view the gallery

  Scenario Outline: Giving up the organizer role ends gallery management
    Given I organized a public huddl that has since ended
    And an attendee shared a photo
    And <role change>
    When I open the completed huddl
    Then the gallery offers no way to upload or delete photos

    Examples:
      | role change                                   |
      | the owner has since made me a member          |
      | the owner has since removed me from the group |
      | I have since left the gallery's group         |

  Scenario: A former organizer who attended can share but cannot moderate
    Given I organized a public huddl that has since ended
    And I held a confirmed RSVP for that huddl
    And an attendee shared a photo
    And the owner has since made me a member
    When I open the completed huddl
    Then I can share photos but cannot remove the attendee's photo

  Scenario Outline: Current organizers can manage photos at a huddl someone else created
    Given I organized a public huddl that has since ended
    And an attendee shared a photo
    When the <role> opens the completed huddl
    Then they can share photos and remove the attendee's photo

    Examples:
      | role            |
      | owner           |
      | other organizer |
